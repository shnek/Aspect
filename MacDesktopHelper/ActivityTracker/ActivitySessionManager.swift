import Foundation
import SwiftData
import Observation
import os.log

// MARK: - ActivitySessionManager

/// Orchestrates activity session recording by bridging ``WindowObserver`` and
/// ``IdleDetector`` events into ``ActivitySession`` records persisted via SwiftData.
///
/// Lifecycle:
/// 1. Call ``startTracking()`` once after the app launches and has a valid
///    ``ModelContext``.
/// 2. Feed app-change events via ``handleAppChange(_:)`` and idle state changes
///    via ``handleIdleChange(isIdle:currentApp:)``. These will typically be
///    called by ``WindowObserver`` and ``IdleDetector`` observation closures set
///    up in the owning view or coordinator.
/// 3. Call ``stopTracking()`` before the app terminates so the in-flight session
///    is persisted cleanly.
///
/// - Note: All methods are ``@MainActor``-isolated because ``@Observable`` and
///   ``ModelContext`` both require main-thread access.
@Observable
@MainActor
final class ActivitySessionManager {

    // MARK: - Observable State

    /// The session currently being recorded, or `nil` when not tracking.
    private(set) var currentSession: ActivitySession?

    /// Whether the manager is actively recording sessions.
    private(set) var isTracking: Bool = false

    // MARK: - Dependencies

    private let modelContext: ModelContext
    private let labelManager: LabelManager
    private let logger = Logger(subsystem: "com.aspect.app", category: "ActivitySessionManager")

    /// Minimum session duration. Sessions shorter than this are discarded to
    /// avoid flooding the store with transient focus flickers.
    private let minimumSessionDuration: TimeInterval = 2

    // MARK: - Init

    init(modelContext: ModelContext, labelManager: LabelManager) {
        self.modelContext = modelContext
        self.labelManager = labelManager
    }

    // MARK: - Tracking Lifecycle

    /// Starts session recording. Safe to call multiple times; subsequent calls
    /// while already tracking are no-ops.
    func startTracking() {
        guard !isTracking else { return }
        closeOrphanedSessions()
        isTracking = true
        logger.info("Activity tracking started.")
    }

    /// Ends the current in-flight session and stops recording.
    func stopTracking() {
        guard isTracking else { return }
        endCurrentSession()
        isTracking = false
        logger.info("Activity tracking stopped.")
    }

    // MARK: - Event Handlers

    /// Call this when ``WindowObserver`` reports a new frontmost application.
    ///
    /// - Parameter info: The newly focused app. Pass `nil` to represent no
    ///   focused app (e.g., when the Finder desktop is frontmost and no window
    ///   title is available).
    func handleAppChange(_ info: WindowObserver.AppInfo?) {
        guard isTracking else { return }

        endCurrentSession()

        guard let info else { return }
        startSession(
            bundleID: info.bundleID,
            appName: info.appName,
            windowTitle: info.windowTitle,
            isIdle: false
        )
    }

    /// Call this when ``IdleDetector`` transitions between idle and active states.
    ///
    /// - Parameters:
    ///   - isIdle: `true` when the system just became idle; `false` when the
    ///     user returned to the machine.
    ///   - currentApp: The frontmost app at the moment the state changed.
    ///     Only used when `isIdle` is `false` (resuming from idle).
    func handleIdleChange(isIdle: Bool, currentApp: WindowObserver.AppInfo?) {
        guard isTracking else { return }

        endCurrentSession()

        if isIdle {
            // Start a placeholder idle session.
            startSession(
                bundleID: "com.aspect.app.idle",
                appName: "Idle",
                windowTitle: "",
                isIdle: true,
                label: "Idle"
            )
        } else {
            // Resume active tracking with the current app, if known.
            guard let app = currentApp else { return }
            startSession(
                bundleID: app.bundleID,
                appName: app.appName,
                windowTitle: app.windowTitle,
                isIdle: false
            )
        }
    }

    // MARK: - Queries

    /// Returns all ``ActivitySession`` records whose ``ActivitySession/startTime``
    /// falls within today's calendar day, sorted by start time ascending.
    func todaySessions() throws -> [ActivitySession] {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            return []
        }

        let descriptor = FetchDescriptor<ActivitySession>(
            predicate: #Predicate { session in
                session.startTime >= startOfDay && session.startTime < endOfDay
            },
            sortBy: [SortDescriptor(\.startTime)]
        )
        return try modelContext.fetch(descriptor)
    }

    // MARK: - Private Helpers

    /// Closes any sessions left open by a previous crash or force-quit.
    ///
    /// Orphaned sessions have `endTime == nil` but are not the current session
    /// (there is no current session at this point). Without this cleanup their
    /// `effectiveDuration` grows indefinitely, inflating daily totals.
    private func closeOrphanedSessions() {
        let descriptor = FetchDescriptor<ActivitySession>(
            predicate: #Predicate { $0.endTime == nil }
        )
        let orphans: [ActivitySession]
        do {
            orphans = try modelContext.fetch(descriptor)
        } catch {
            logger.error("Failed to fetch orphaned sessions: \(error, privacy: .public)")
            return
        }

        guard !orphans.isEmpty else { return }

        for session in orphans {
            let closeTime = session.durationSeconds > 0
                ? session.startTime.addingTimeInterval(session.durationSeconds)
                : session.startTime
            session.end(at: closeTime)
        }

        do {
            try modelContext.save()
            logger.info("Closed \(orphans.count) orphaned session(s) from a previous run.")
        } catch {
            logger.error("Failed to save orphan cleanup: \(error, privacy: .public)")
        }
    }

    /// Closes the current session, discards it if it is too short, and saves
    /// the context when the session is worth keeping.
    private func endCurrentSession() {
        guard let session = currentSession else { return }

        let endTime = Date()
        session.end(at: endTime)

        if session.durationSeconds < minimumSessionDuration {
            // Discard noise — delete the object from the context if it was inserted.
            modelContext.delete(session)
            logger.debug("Discarded short session (\(session.durationSeconds, format: .fixed(precision: 2))s) for \(session.appBundleID, privacy: .public).")
        } else {
            do {
                try modelContext.save()
                logger.debug("Saved session for \(session.appBundleID, privacy: .public): \(session.durationSeconds, format: .fixed(precision: 1))s.")
            } catch {
                logger.error("Failed to save session: \(error, privacy: .public)")
            }
        }

        currentSession = nil
    }

    /// Creates a new ``ActivitySession``, resolves its label, inserts it into
    /// the context, and assigns it to ``currentSession``.
    private func startSession(
        bundleID: String,
        appName: String,
        windowTitle: String,
        isIdle: Bool,
        label: String? = nil
    ) {
        let resolvedLabel: String
        if isIdle {
            resolvedLabel = label ?? "Idle"
        } else {
            resolvedLabel = label ?? labelManager.resolveLabel(
                bundleID: bundleID,
                windowTitle: windowTitle
            )
        }

        let session = ActivitySession(
            appBundleID: bundleID,
            appName: appName,
            windowTitle: windowTitle,
            startTime: Date(),
            label: resolvedLabel,
            isIdle: isIdle
        )

        modelContext.insert(session)
        currentSession = session

        logger.debug("Started session: \(appName, privacy: .public) [\(resolvedLabel, privacy: .public)]")
    }
}
