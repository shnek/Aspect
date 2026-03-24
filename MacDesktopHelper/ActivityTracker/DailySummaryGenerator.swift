import Foundation
import SwiftData
import os.log

// MARK: - DailySummaryGenerator

/// Derives a ``DailySummary`` from the ``ActivitySession`` records stored for a
/// given calendar day.
///
/// The generator either updates an existing ``DailySummary`` row for that date
/// or creates a new one, then persists it via SwiftData. Callers can hold a
/// reference to the returned object—it is a live SwiftData model that will
/// reflect any future ``generateSummary(for:)`` calls on the same date.
@MainActor
final class DailySummaryGenerator {

    // MARK: - Dependencies

    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.aspect.app", category: "DailySummaryGenerator")

    // MARK: - Init

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Public API

    /// Generates (or refreshes) a ``DailySummary`` for the calendar day that
    /// contains `date`. The summary is persisted before being returned.
    ///
    /// - Parameter date: Any point in time within the desired calendar day.
    /// - Returns: The upserted ``DailySummary`` for that day.
    @discardableResult
    func generateSummary(for date: Date) throws -> DailySummary {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            throw DailySummaryError.invalidDate(date)
        }

        // Fetch all completed sessions that overlap this calendar day.
        // A session overlaps if it starts before dayEnd AND ends after dayStart.
        // This handles sessions that span midnight so their contribution is split
        // correctly across both days.
        let sessionDescriptor = FetchDescriptor<ActivitySession>(
            predicate: #Predicate { session in
                session.startTime < dayEnd && session.endTime != nil && session.endTime! > dayStart
            }
        )
        let sessions = try modelContext.fetch(sessionDescriptor)

        // Aggregate durations per label and totals.
        var labelBreakdown: [String: Double] = [:]
        var totalTrackedSeconds: Double = 0
        var totalIdleSeconds: Double = 0

        for session in sessions {
            // Skip in-flight sessions — they have no reliable duration yet.
            guard let sessionEnd = session.endTime else { continue }

            // Clamp the session's interval to this day's boundaries so that a
            // session spanning midnight only contributes the portion that falls
            // within this day.
            let clampedStart = max(session.startTime, dayStart)
            let clampedEnd   = min(sessionEnd, dayEnd)
            let duration = max(0, clampedEnd.timeIntervalSince(clampedStart))
            totalTrackedSeconds += duration

            if session.isIdle {
                totalIdleSeconds += duration
            } else {
                labelBreakdown[session.label, default: 0] += duration
            }
        }

        // Find or create the DailySummary row for this day.
        let summary = try findOrCreateSummary(for: dayStart)
        summary.labelBreakdown = labelBreakdown
        summary.totalTrackedSeconds = totalTrackedSeconds
        summary.totalIdleSeconds = totalIdleSeconds

        do {
            try modelContext.save()
        } catch {
            logger.error("Failed to save DailySummary for \(dayStart, privacy: .public): \(error, privacy: .public)")
            throw error
        }

        logger.debug("Generated summary for \(dayStart, privacy: .public): \(totalTrackedSeconds, format: .fixed(precision: 1))s tracked, \(totalIdleSeconds, format: .fixed(precision: 1))s idle.")
        return summary
    }

    /// Convenience method that generates (or refreshes) the summary for today.
    @discardableResult
    func todaySummary() throws -> DailySummary {
        try generateSummary(for: Date())
    }

    // MARK: - Private Helpers

    /// Returns the existing ``DailySummary`` row for `dayStart`, or inserts and
    /// returns a new one. `dayStart` must be midnight for reliable matching.
    private func findOrCreateSummary(for dayStart: Date) throws -> DailySummary {
        let descriptor = FetchDescriptor<DailySummary>(
            predicate: #Predicate { summary in
                summary.date == dayStart
            }
        )

        if let existing = try modelContext.fetch(descriptor).first {
            return existing
        }

        let summary = DailySummary(date: dayStart)
        modelContext.insert(summary)
        return summary
    }
}

// MARK: - DailySummaryError

enum DailySummaryError: LocalizedError {
    case invalidDate(Date)

    var errorDescription: String? {
        switch self {
        case .invalidDate(let date):
            return "Could not compute day bounds for date: \(date)"
        }
    }
}
