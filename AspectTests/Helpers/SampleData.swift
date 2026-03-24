import Foundation
@testable import Aspect

// MARK: - SampleData

/// Factory helpers that produce model instances and value types for use in tests.
///
/// All methods are pure (no SwiftData container required); callers insert the
/// returned objects into a container when persistence is needed.
enum SampleData {

    // MARK: - ActivitySession

    static func activitySession(
        appBundleID: String = "com.example.app",
        appName: String = "ExampleApp",
        windowTitle: String = "Window",
        label: String = "Work",
        durationSeconds: Double = 60,
        isIdle: Bool = false,
        startTime: Date = Date(timeIntervalSinceReferenceDate: 0),
        endTime: Date? = Date(timeIntervalSinceReferenceDate: 60)
    ) -> ActivitySession {
        ActivitySession(
            appBundleID: appBundleID,
            appName: appName,
            windowTitle: windowTitle,
            startTime: startTime,
            endTime: endTime,
            durationSeconds: durationSeconds,
            label: label,
            isIdle: isIdle
        )
    }

    // MARK: - LabelRule

    static func labelRule(
        label: String = "Work",
        matchType: MatchType = .bundleID,
        matchValue: String = "com.example.app",
        priority: Int = 0,
        appBundleID: String? = nil
    ) -> LabelRule {
        LabelRule(
            label: label,
            matchType: matchType,
            matchValue: matchValue,
            appBundleID: appBundleID,
            priority: priority
        )
    }

    // MARK: - CalendarAccount

    static func calendarAccount(
        provider: CalendarProvider = .google,
        emailAddress: String = "test@example.com",
        displayName: String = "Test Account"
    ) -> CalendarAccount {
        CalendarAccount(
            displayName: displayName,
            emailAddress: emailAddress,
            provider: provider
        )
    }

    // MARK: - CalendarEvent

    static func calendarEvent(
        id: String = "event-1",
        summary: String = "Team Meeting",
        description: String? = nil,
        startDate: Date = Date(timeIntervalSinceReferenceDate: 0),
        endDate: Date = Date(timeIntervalSinceReferenceDate: 3600),
        attendees: [String] = []
    ) -> CalendarEvent {
        CalendarEvent(
            id: id,
            summary: summary,
            description: description,
            startDate: startDate,
            endDate: endDate,
            isAllDay: false,
            location: nil,
            lastModified: Date(timeIntervalSinceReferenceDate: 0),
            status: .confirmed,
            organizer: nil,
            attendees: attendees
        )
    }

    // MARK: - SyncedEventRecord

    static func syncedEventRecord(
        originAccountID: UUID = UUID(),
        originEventID: String = "origin-event-1",
        targetAccountID: UUID = UUID(),
        targetEventID: String = "target-event-1",
        fingerprint: String = "abc123"
    ) -> SyncedEventRecord {
        SyncedEventRecord(
            originAccountID: originAccountID,
            originEventID: originEventID,
            targetAccountID: targetAccountID,
            targetEventID: targetEventID,
            eventFingerprint: fingerprint
        )
    }
}
