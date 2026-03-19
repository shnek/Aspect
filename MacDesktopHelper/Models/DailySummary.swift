import Foundation
import SwiftData

// MARK: - DailySummary

@Model
final class DailySummary {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    /// The calendar date this summary covers. Time components are stripped on init.
    var date: Date
    /// Label -> seconds mapping, persisted as JSON-encoded `Data`.
    /// Use `labelBreakdown` for all read/write access.
    var labelBreakdownData: Data
    var totalTrackedSeconds: Double
    var totalIdleSeconds: Double

    // MARK: - Init

    init(
        id: UUID = UUID(),
        date: Date,
        labelBreakdown: [String: Double] = [:],
        totalTrackedSeconds: Double = 0,
        totalIdleSeconds: Double = 0
    ) {
        self.id = id
        self.date = Calendar.current.startOfDay(for: date)
        self.labelBreakdownData = (try? JSONEncoder().encode(labelBreakdown)) ?? Data()
        self.totalTrackedSeconds = totalTrackedSeconds
        self.totalIdleSeconds = totalIdleSeconds
    }

    // MARK: - Computed Properties

    /// Label -> seconds mapping decoded from the persisted JSON data.
    var labelBreakdown: [String: Double] {
        get {
            (try? JSONDecoder().decode([String: Double].self, from: labelBreakdownData)) ?? [:]
        }
        set {
            labelBreakdownData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    /// Active (non-idle) seconds.
    var totalActiveSeconds: Double { totalTrackedSeconds - totalIdleSeconds }

    /// The label that consumed the most time today, if any data exists.
    var dominantLabel: String? {
        labelBreakdown.max(by: { $0.value < $1.value })?.key
    }
}
