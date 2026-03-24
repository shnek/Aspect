import XCTest
import SwiftData
@testable import Aspect

@MainActor
final class DailySummaryGeneratorTests: XCTestCase {

    // MARK: - State

    private var container: ModelContainer!
    private var context: ModelContext!
    private var generator: DailySummaryGenerator!

    // MARK: - Setup / Teardown

    override func setUp() async throws {
        try await super.setUp()
        container = try TestContainer.make()
        context   = ModelContext(container)
        generator = DailySummaryGenerator(modelContext: context)
    }

    override func tearDown() async throws {
        generator = nil
        context   = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func startOfToday() -> Date {
        Calendar.current.startOfDay(for: Date())
    }

    private func insertSession(
        label: String = "Work",
        duration: Double = 60,
        isIdle: Bool = false,
        hasEndTime: Bool = true,
        offset: TimeInterval = 0
    ) {
        let start = startOfToday().addingTimeInterval(offset)
        let end: Date? = hasEndTime ? start.addingTimeInterval(duration) : nil
        let session = ActivitySession(
            appBundleID: "com.test.app",
            appName: "TestApp",
            startTime: start,
            endTime: end,
            durationSeconds: hasEndTime ? duration : 0,
            label: label,
            isIdle: isIdle
        )
        context.insert(session)
    }

    // MARK: - Tests

    func testEmptySessionsProducesZeroSummary() throws {
        let summary = try generator.generateSummary(for: Date())
        XCTAssertEqual(summary.totalTrackedSeconds, 0)
        XCTAssertEqual(summary.totalIdleSeconds, 0)
        XCTAssertTrue(summary.labelBreakdown.isEmpty)
    }

    func testSingleSessionAggregatesCorrectly() throws {
        insertSession(label: "Coding", duration: 1800)
        try context.save()

        let summary = try generator.generateSummary(for: Date())
        XCTAssertEqual(summary.totalTrackedSeconds, 1800, accuracy: 0.01)
        let coding = try XCTUnwrap(summary.labelBreakdown["Coding"])
        XCTAssertEqual(coding, 1800, accuracy: 0.01)
    }

    func testIdleSessionsCountedSeparately() throws {
        insertSession(label: "Work", duration: 600, isIdle: false, offset: 0)
        insertSession(label: "Other", duration: 300, isIdle: true, offset: 700)
        try context.save()

        let summary = try generator.generateSummary(for: Date())
        XCTAssertEqual(summary.totalTrackedSeconds, 900, accuracy: 0.01)
        XCTAssertEqual(summary.totalIdleSeconds, 300, accuracy: 0.01)
        // Idle sessions should NOT appear in the label breakdown.
        XCTAssertNil(summary.labelBreakdown["Other"])
        let work = try XCTUnwrap(summary.labelBreakdown["Work"])
        XCTAssertEqual(work, 600, accuracy: 0.01)
    }

    func testMultipleLabels() throws {
        insertSession(label: "Work", duration: 3600, offset: 0)
        insertSession(label: "Slack", duration: 900, offset: 3700)
        insertSession(label: "Work", duration: 1800, offset: 4700)
        try context.save()

        let summary = try generator.generateSummary(for: Date())
        let work = try XCTUnwrap(summary.labelBreakdown["Work"])
        XCTAssertEqual(work, 5400, accuracy: 0.01)
        let slack = try XCTUnwrap(summary.labelBreakdown["Slack"])
        XCTAssertEqual(slack, 900, accuracy: 0.01)
    }

    func testActiveSessionsSkipped() throws {
        // A session with no endTime (in-flight) should be excluded.
        insertSession(label: "Work", duration: 999, hasEndTime: false)
        try context.save()

        let summary = try generator.generateSummary(for: Date())
        XCTAssertEqual(summary.totalTrackedSeconds, 0)
    }

    func testUpsertUpdatesExistingRow() throws {
        insertSession(label: "Work", duration: 1200)
        try context.save()

        let first = try generator.generateSummary(for: Date())
        XCTAssertEqual(first.totalTrackedSeconds, 1200, accuracy: 0.01)

        // Insert an additional session and regenerate.
        insertSession(label: "Work", duration: 600, offset: 2000)
        try context.save()

        let second = try generator.generateSummary(for: Date())
        // There must still be exactly one DailySummary row.
        let all = try context.fetch(FetchDescriptor<DailySummary>())
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(second.totalTrackedSeconds, 1800, accuracy: 0.01)
    }
}
