import Foundation
import SwiftData
import Observation
import os.log

// MARK: - ActivityCoordinator

/// Top-level coordinator that owns every activity-tracking component and wires
/// their events together.
///
/// Lifecycle:
/// 1. Create one instance at app startup, passing the app's ``ModelContext``.
/// 2. Inject it into the SwiftUI environment via `.environment(coordinator)`.
/// 3. Call ``startTracking()`` / ``stopTracking()`` from the UI.
///
/// Observation loop:
/// - A ``Task`` runs a `withObservationTracking` loop that fires whenever
///   ``WindowObserver/currentApp`` changes and forwards the event to
///   ``ActivitySessionManager/handleAppChange(_:)``.
/// - A second loop watches ``IdleDetector/isIdle`` and calls
///   ``ActivitySessionManager/handleIdleChange(isIdle:currentApp:)``.
/// - The idle-to-active ``Notification`` is observed so that session boundaries
///   can be inserted the moment the user returns, even between poll ticks.
/// - A periodic summary task regenerates today's ``DailySummary`` every 5 minutes
///   while tracking is active, keeping the menu bar widget current.
@Observable
@MainActor
final class ActivityCoordinator {

    // MARK: - Child Components

    let windowObserver: WindowObserver
    let idleDetector: IdleDetector
    let sessionManager: ActivitySessionManager
    let labelManager: LabelManager
    let summaryGenerator: DailySummaryGenerator

    // MARK: - Observable State

    /// `true` while all observers are running and sessions are being recorded.
    private(set) var isTracking: Bool = false

    // MARK: - Private State

    @ObservationIgnored
    nonisolated(unsafe) private var observationTask: Task<Void, Never>?
    @ObservationIgnored
    nonisolated(unsafe) private var idleObservationTask: Task<Void, Never>?
    @ObservationIgnored
    nonisolated(unsafe) private var summaryTask: Task<Void, Never>?
    @ObservationIgnored
    nonisolated(unsafe) private var becameActiveObserver: (any NSObjectProtocol)?

    private let logger = Logger(subsystem: "com.aspect.app", category: "ActivityCoordinator")

    // MARK: - Summary refresh interval

    private static let summaryRefreshInterval: Duration = .seconds(300)

    // MARK: - Init

    init(modelContext: ModelContext) {
        let labelManager = LabelManager(modelContext: modelContext)
        self.labelManager = labelManager
        self.windowObserver = WindowObserver()
        self.idleDetector = IdleDetector()
        self.sessionManager = ActivitySessionManager(modelContext: modelContext, labelManager: labelManager)
        self.summaryGenerator = DailySummaryGenerator(modelContext: modelContext)

        seedDefaultRulesIfNeeded(modelContext: modelContext)
    }

    // MARK: - Lifecycle

    deinit {
        // Tasks are Sendable; safe to cancel from deinit.
        observationTask?.cancel()
        idleObservationTask?.cancel()
        summaryTask?.cancel()
        // NotificationCenter observer is removed in stopTracking(); if the
        // object is released without stopTracking() being called, remove here.
        // becameActiveObserver holds AnyObject — removal is not @MainActor-isolated.
        if let token = becameActiveObserver {
            NotificationCenter.default.removeObserver(token)
        }
    }

    // MARK: - Public API

    /// Starts all observers and begins recording sessions. No-op if already tracking.
    func startTracking() {
        guard !isTracking else { return }
        isTracking = true

        windowObserver.start()
        idleDetector.start()
        sessionManager.startTracking()

        startAppObservationLoop()
        startIdleObservationLoop()
        subscribeToIdleBecameActiveNotification()
        startPeriodicSummaryTask()

        logger.info("ActivityCoordinator: tracking started.")
    }

    /// Stops all observers, ends the in-flight session, and cleans up tasks. No-op if not tracking.
    func stopTracking() {
        guard isTracking else { return }
        isTracking = false

        sessionManager.stopTracking()
        windowObserver.stop()
        idleDetector.stop()

        observationTask?.cancel()
        observationTask = nil

        idleObservationTask?.cancel()
        idleObservationTask = nil

        summaryTask?.cancel()
        summaryTask = nil

        if let token = becameActiveObserver {
            NotificationCenter.default.removeObserver(token)
            becameActiveObserver = nil
        }

        // Generate a final summary for today now that the session has ended.
        do {
            try summaryGenerator.generateSummary(for: Date())
        } catch {
            logger.error("ActivityCoordinator: failed to generate summary on stop: \(error, privacy: .public)")
        }

        logger.info("ActivityCoordinator: tracking stopped.")
    }

    // MARK: - Observation Loops

    /// Runs a `withObservationTracking` loop that re-fires whenever
    /// `windowObserver.currentApp` changes, forwarding changes to the session manager.
    ///
    /// Uses the checked-continuation pattern: `onChange` fires synchronously on
    /// whatever thread mutated the property, and resumes the async Task so the
    /// handler always runs back on the `@MainActor` executor.
    private func startAppObservationLoop() {
        observationTask?.cancel()

        observationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }

                // Register observation and suspend until the property changes.
                // `onChange` is called synchronously by the Observation runtime
                // on the mutating thread; `withCheckedContinuation` transfers
                // control back to this Task (on the MainActor executor).
                // withObservationTracking's onChange is one-shot per call: it fires
                // exactly once (before the property is updated) then deregisters.
                // There is therefore no risk of double-resuming this continuation.
                // CheckedContinuation.resume() is safe to call from any thread;
                // the suspended Task resumes on its original executor (@MainActor).
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    withObservationTracking {
                        _ = self.windowObserver.currentApp
                    } onChange: {
                        continuation.resume()
                    }
                }

                guard !Task.isCancelled else { return }

                // Read the new value and forward it to the session manager.
                // We re-read after the continuation resumes so we get the
                // value that is current *now* (the onChange closure fires
                // before the property is updated).
                self.sessionManager.handleAppChange(self.windowObserver.currentApp)
            }
        }
    }

    /// Runs a `withObservationTracking` loop that re-fires whenever
    /// `idleDetector.isIdle` changes, forwarding the transition to the session manager.
    private func startIdleObservationLoop() {
        idleObservationTask?.cancel()

        idleObservationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }

                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    withObservationTracking {
                        _ = self.idleDetector.isIdle
                    } onChange: {
                        continuation.resume()
                    }
                }

                guard !Task.isCancelled else { return }

                self.sessionManager.handleIdleChange(
                    isIdle: self.idleDetector.isIdle,
                    currentApp: self.windowObserver.currentApp
                )
            }
        }
    }

    /// Fires ``DailySummaryGenerator/generateSummary(for:)`` every 5 minutes
    /// while tracking is active. The resulting ``DailySummary`` update propagates
    /// to any SwiftUI view that holds a `@Query` on that model — including the
    /// menu bar widget.
    private func startPeriodicSummaryTask() {
        summaryTask?.cancel()

        summaryTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: Self.summaryRefreshInterval)
                } catch {
                    // Task was cancelled — exit cleanly.
                    return
                }

                guard !Task.isCancelled, let self else { return }

                do {
                    try self.summaryGenerator.generateSummary(for: Date())
                    self.logger.debug("ActivityCoordinator: periodic summary refreshed.")
                } catch {
                    self.logger.error("ActivityCoordinator: periodic summary failed: \(error, privacy: .public)")
                }
            }
        }
    }

    /// Subscribes to the idle-to-active notification so we can split sessions
    /// immediately when the user returns, independent of the poll cycle.
    private func subscribeToIdleBecameActiveNotification() {
        becameActiveObserver = NotificationCenter.default.addObserver(
            forName: .idleDetectorDidBecomeActive,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // The notification is delivered on .main; the closure is not
            // @MainActor-isolated, so we hop explicitly.
            Task { @MainActor [weak self] in
                guard let self, self.isTracking else { return }
                self.sessionManager.handleIdleChange(
                    isIdle: false,
                    currentApp: self.windowObserver.currentApp
                )
                self.logger.debug("ActivityCoordinator: idle → active notification received.")
            }
        }
    }

    // MARK: - Default Rule Seeding

    /// Inserts a set of sensible default ``LabelRule`` records on first launch.
    ///
    /// The check is intentionally lightweight: if *any* rule already exists the
    /// method is a no-op, which avoids re-seeding after the user deletes all
    /// rules. Change the `fetchLimit` to 0 if you want a stricter "never seed
    /// twice" guarantee keyed on a separate UserDefaults flag.
    private func seedDefaultRulesIfNeeded(modelContext: ModelContext) {
        var probe = FetchDescriptor<LabelRule>()
        probe.fetchLimit = 1

        do {
            let existing = try modelContext.fetch(probe)
            guard existing.isEmpty else { return }
        } catch {
            logger.error("ActivityCoordinator: failed to probe LabelRule store: \(error, privacy: .public)")
            return
        }

        let defaults: [(bundleID: String, label: String)] = [
            ("com.apple.Safari",            "Browsing"),
            ("com.google.Chrome",           "Browsing"),
            ("com.microsoft.VSCode",        "Programming"),
            ("com.apple.dt.Xcode",          "Programming"),
            ("com.tinyspeck.slackmacgap",   "Communication"),
            ("com.apple.mail",              "Communication"),
            ("us.zoom.xos",                 "Communication"),
            ("com.microsoft.teams2",        "Communication"),
            ("com.apple.Terminal",          "Programming"),
            ("com.googlecode.iterm2",       "Programming"),
        ]

        for entry in defaults {
            let rule = LabelRule(
                label: entry.label,
                matchType: .bundleID,
                matchValue: entry.bundleID,
                appBundleID: nil,
                priority: 0
            )
            modelContext.insert(rule)
        }

        do {
            try modelContext.save()
            labelManager.invalidateCache()
            logger.info("ActivityCoordinator: seeded \(defaults.count) default label rules.")
        } catch {
            logger.error("ActivityCoordinator: failed to save default label rules: \(error, privacy: .public)")
        }
    }
}
