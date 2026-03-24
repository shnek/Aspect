import Foundation
import SwiftData
import os

@Model
final class ActivitySession {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    var appBundleID: String
    var appName: String
    var windowTitle: String
    var startTime: Date
    var endTime: Date?
    /// Stored duration in seconds. Updated when the session ends via `end()`.
    var durationSeconds: Double
    var label: String
    var isIdle: Bool

    // MARK: - Init

    init(
        id: UUID = UUID(),
        appBundleID: String,
        appName: String,
        windowTitle: String = "",
        startTime: Date = Date(),
        endTime: Date? = nil,
        durationSeconds: Double = 0,
        label: String = "Other",
        isIdle: Bool = false
    ) {
        self.id = id
        self.appBundleID = appBundleID
        self.appName = appName
        self.windowTitle = windowTitle
        self.startTime = startTime
        self.endTime = endTime
        self.durationSeconds = durationSeconds
        self.label = label
        self.isIdle = isIdle
    }

    // MARK: - Computed Properties

    /// Whether this session is currently active (no end time recorded yet).
    var isActive: Bool { endTime == nil }

    /// Live duration — uses `endTime` when available, otherwise measures from `startTime` to now.
    var effectiveDuration: TimeInterval {
        (endTime ?? Date()).timeIntervalSince(startTime)
    }

    // MARK: - Mutations

    /// Closes an active session, recording `endTime` and storing `durationSeconds`.
    /// If `date` is before `startTime`, it is clamped to `startTime` (duration = 0).
    func end(at date: Date = Date()) {
        guard endTime == nil else { return }
        if date < startTime {
            let logger = Logger(subsystem: "com.aspect.app", category: "ActivitySession")
            logger.warning(
                "end(at:) called with date \(date) before startTime \(self.startTime) for session \(self.id) (\(self.appName)). Clamping to startTime."
            )
        }
        let clampedDate = max(date, startTime)
        endTime = clampedDate
        durationSeconds = clampedDate.timeIntervalSince(startTime)
    }
}
