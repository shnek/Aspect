import XCTest
@testable import Aspect

final class DailySummaryTests: XCTestCase {

    // MARK: - Init

    func testInitStripsTimeComponents() {
        let noon = Calendar.current.date(
            bySettingHour: 12, minute: 30, second: 0,
            of: Date(timeIntervalSinceReferenceDate: 0)
        )!
        let summary = DailySummary(date: noon)
        let dayStart = Calendar.current.startOfDay(for: noon)
        XCTAssertEqual(summary.date, dayStart)
    }

    // MARK: - labelBreakdown

    func testLabelBreakdownRoundTrip() {
        let summary = DailySummary(date: Date())
        let breakdown: [String: Double] = ["Work": 3600, "Slack": 900, "Other": 120]
        summary.labelBreakdown = breakdown
        XCTAssertEqual(summary.labelBreakdown["Work"], 3600)
        XCTAssertEqual(summary.labelBreakdown["Slack"], 900)
        XCTAssertEqual(summary.labelBreakdown["Other"], 120)
    }

    // MARK: - Computed Properties

    func testTotalActiveSeconds() {
        let summary = DailySummary(
            date: Date(),
            totalTrackedSeconds: 3600,
            totalIdleSeconds: 600
        )
        XCTAssertEqual(summary.totalActiveSeconds, 3000, accuracy: 0.001)
    }

    func testDominantLabel() {
        let summary = DailySummary(date: Date())
        summary.labelBreakdown = ["Work": 3600, "Social": 900, "Other": 300]
        XCTAssertEqual(summary.dominantLabel, "Work")
    }

    func testDominantLabelNilWhenEmpty() {
        let summary = DailySummary(date: Date())
        XCTAssertNil(summary.dominantLabel)
    }
}
