import Foundation
import SwiftData
import os

// MARK: - SyncScheduler

/// Timer-based scheduler that drives `SyncEngine` from the main actor.
///
/// Exposes `@Observable` state for UI binding: `isSyncing`, `lastSyncDate`,
/// `lastSyncResult`, `syncError`, and `syncHistory`.
///
/// - Uses a `Task.sleep` loop (not `Timer`) so cancellation is clean and
///   the loop does not hold onto a run-loop reference.
/// - Observes the `syncNowRequested` notification posted by the menu bar
///   "Sync Now" button, bridging it to `syncNow()` on the main actor.
/// - Calls `ProcessInfo.beginActivity` during each sync to prevent App Nap.
@Observable
@MainActor
final class SyncScheduler {

    // MARK: - Observable State

    /// Set to `true` while a sync is running.
    var isSyncing: Bool = false
    /// Timestamp of the most recently completed sync.
    var lastSyncDate: Date?
    /// Result of the most recently completed sync.
    var lastSyncResult: SyncResult?
    /// Human-readable description of the last error, if any.
    var syncError: String?
    /// Whether the 15-minute repeating timer is active.
    var isAutoSyncEnabled: Bool = true
    /// Most recent sync results, newest first. Capped at `maxHistoryCount`.
    var syncHistory: [SyncResult] = []

    // MARK: - Constants

    private static let syncIntervalSeconds: Double = 15 * 60
    private static let maxHistoryCount = 10

    // MARK: - Logging

    private let logger = Logger(subsystem: "com.aspect.app", category: "SyncScheduler")

    // MARK: - Private

    private let syncEngine: SyncEngine
    /// Token for the `syncNowRequested` notification observer.
    /// `nonisolated(unsafe)` allows access from deinit (which is nonisolated in Swift 6).
    /// Safe because deinit runs after all other references are gone.
    @ObservationIgnored
    nonisolated(unsafe) private var notificationObserver: (any NSObjectProtocol)?
    /// Background loop task — cancel to stop the scheduler.
    @ObservationIgnored
    nonisolated(unsafe) private var schedulerTask: Task<Void, Never>?

    // MARK: - Init

    init(syncEngine: SyncEngine) {
        self.syncEngine = syncEngine
    }

    deinit {
        schedulerTask?.cancel()
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Lifecycle

    /// Starts the 15-minute repeating timer and wires up the notification
    /// observer. Triggers an immediate sync on launch.
    func startScheduler() {
        stopScheduler()

        // Store the observer token so we can remove it precisely on stop/deinit.
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .syncNowRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.syncNow()
            }
        }

        schedulerTask = Task { [weak self] in
            // Sync immediately on launch.
            await self?.syncNow()

            while !Task.isCancelled {
                try? await Task.sleep(
                    for: .seconds(SyncScheduler.syncIntervalSeconds)
                )
                guard !Task.isCancelled else { break }
                // Re-check auto-sync preference after waking.
                if self?.isAutoSyncEnabled == true {
                    await self?.syncNow()
                }
            }
        }
    }

    /// Cancels the repeating timer and removes the notification observer.
    func stopScheduler() {
        schedulerTask?.cancel()
        schedulerTask = nil
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
            notificationObserver = nil
        }
    }

    /// Performs a sync immediately, regardless of the timer state.
    ///
    /// Re-entrant calls while a sync is already running are silently ignored —
    /// `isSyncing` acts as a guard.
    func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        syncError = nil

        logger.info("Sync requested")

        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.background, .idleSystemSleepDisabled],
            reason: "Aspect calendar sync"
        )

        do {
            let result = try await syncEngine.performSync()
            lastSyncResult = result
            lastSyncDate = result.timestamp
            appendToHistory(result)

            if !result.errors.isEmpty {
                syncError = "\(result.errors.count) error(s) during sync — check Sync Status for details."
                logger.warning("Sync finished with \(result.errors.count) error(s)")
            } else {
                logger.info("Sync succeeded — \(result.eventsCreated) created, \(result.eventsUpdated) updated, \(result.eventsDeleted) deleted")
            }
        } catch {
            syncError = error.localizedDescription
            logger.error("Sync failed: \(error.localizedDescription)")
        }

        ProcessInfo.processInfo.endActivity(activity)
        isSyncing = false
    }

    // MARK: - Computed

    /// The projected time of the next automatic sync, or `nil` when auto-sync
    /// is disabled or no sync has completed yet.
    var nextSyncDate: Date? {
        guard isAutoSyncEnabled, let last = lastSyncDate else { return nil }
        return last.addingTimeInterval(Self.syncIntervalSeconds)
    }

    // MARK: - Private Helpers

    private func appendToHistory(_ result: SyncResult) {
        syncHistory.insert(result, at: 0)
        if syncHistory.count > Self.maxHistoryCount {
            syncHistory = Array(syncHistory.prefix(Self.maxHistoryCount))
        }
    }
}
