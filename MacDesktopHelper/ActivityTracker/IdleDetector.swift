import CoreGraphics
import Observation
import SwiftUI

// MARK: - IdleDetector.Notifications

extension Notification.Name {
    /// Posted on `NotificationCenter.default` when the user returns from idle.
    ///
    /// Observers (e.g. a session manager) should use this to split the current
    /// activity session at the point the user became active again.
    static let idleDetectorDidBecomeActive = Notification.Name("IdleDetector.didBecomeActive")
}

// MARK: - IdleDetector

/// Detects user idle periods by polling the time since the last input event.
///
/// Uses `CGEventSource.secondsSinceLastEventType` with the combined session
/// state so that both local and remote (e.g. screen-sharing) input is counted.
/// The idle threshold is persisted in `UserDefaults` via `@AppStorage` so the
/// user can configure it from preferences.
@Observable
@MainActor
final class IdleDetector {

    // MARK: - Observable State

    /// `true` while the user has been inactive for longer than `idleThresholdSeconds`.
    private(set) var isIdle: Bool = false

    /// Seconds of inactivity required before `isIdle` flips to `true`.
    /// Backed by `UserDefaults` key `"idleThreshold"`; defaults to 300 (5 min).
    @ObservationIgnored
    @AppStorage("idleThreshold") var idleThresholdSeconds: TimeInterval = 300

    // MARK: - Private State

    @ObservationIgnored
    private var pollTask: Task<Void, Never>?

    /// How often (in seconds) idle state is re-evaluated.
    private let pollInterval: TimeInterval = 30

    // MARK: - Lifecycle

    deinit {
        // pollTask is a Task<Void, Never>; Task.cancel() is safe to call from any
        // context (Task is Sendable). @MainActor-isolated stored properties must not
        // be accessed from deinit in Swift 6 — pollTask cancel is the only cleanup needed.
        pollTask?.cancel()
    }

    // MARK: - Public API

    /// Starts the idle-detection poll loop.
    ///
    /// Calling this while already running is a no-op.
    func start() {
        guard pollTask == nil else { return }
        startPollTask()
    }

    /// Stops the poll loop and resets `isIdle` to `false`.
    func stop() {
        pollTask?.cancel()
        pollTask = nil
        isIdle = false
    }

    // MARK: - Private Helpers

    private func startPollTask() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.pollInterval ?? 30))
                guard !Task.isCancelled, let self else { break }
                self.evaluateIdleState()
            }
        }
    }

    /// Reads the seconds-since-last-input and updates `isIdle` accordingly.
    private func evaluateIdleState() {
        let idleSeconds = secondsSinceLastInput()
        let wasIdle = isIdle

        isIdle = idleSeconds > idleThresholdSeconds

        // On the idle → active transition, notify observers so that session
        // boundaries can be inserted at the correct point in time.
        if wasIdle && !isIdle {
            NotificationCenter.default.post(
                name: .idleDetectorDidBecomeActive,
                object: self
            )
        }
    }

    /// Returns the number of seconds since the most recent keyboard or mouse
    /// input, using the combined session state source (covers both local and
    /// remote sessions).
    ///
    /// Uses the "any hardware event" trick: passing `CGEventType(rawValue: ~0)`
    /// — which is outside the defined range — causes `CGEventSource` to return
    /// the time since *any* hardware event, equivalent to checking all types at
    /// once. This is the standard approach documented in Apple developer forums
    /// and used by system utilities like `ioreg`.
    private func secondsSinceLastInput() -> TimeInterval {
        // ~0 as UInt32 gives 4294967295, which CGEventSource treats as
        // "return minimum across all event types" — i.e. time since any event.
        let anyEventType = CGEventType(rawValue: ~UInt32(0))! // safe: this rawValue is always valid for the sentinel query
        return CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: anyEventType
        )
    }
}
