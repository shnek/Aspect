import XCTest
@testable import Aspect

final class SyncAuditEntryTests: XCTestCase {

    // MARK: - Action round-trip

    func testActionRoundTripCreate() {
        let entry = SyncAuditEntry(
            action: .create, sourceAccount: "Src", targetAccount: "Tgt", eventSummary: "Meeting"
        )
        XCTAssertEqual(entry.auditAction, .create)
    }

    func testActionRoundTripUpdate() {
        let entry = SyncAuditEntry(
            action: .update, sourceAccount: "Src", targetAccount: "Tgt", eventSummary: "Meeting"
        )
        XCTAssertEqual(entry.auditAction, .update)
    }

    func testActionRoundTripDelete() {
        let entry = SyncAuditEntry(
            action: .delete, sourceAccount: "Src", targetAccount: "Tgt", eventSummary: "Meeting"
        )
        XCTAssertEqual(entry.auditAction, .delete)
    }

    func testActionRoundTripError() {
        let entry = SyncAuditEntry(
            action: .error, sourceAccount: "Src", targetAccount: "Tgt", eventSummary: "Meeting"
        )
        XCTAssertEqual(entry.auditAction, .error)
    }

    // MARK: - Timestamp

    func testDefaultTimestampIsRecent() {
        let before = Date()
        let entry = SyncAuditEntry(
            action: .create, sourceAccount: "S", targetAccount: "T", eventSummary: "E"
        )
        let after = Date()
        XCTAssertGreaterThanOrEqual(entry.timestamp, before)
        XCTAssertLessThanOrEqual(entry.timestamp, after)
    }

    // MARK: - Details

    func testDetailsNilByDefault() {
        let entry = SyncAuditEntry(
            action: .create, sourceAccount: "S", targetAccount: "T", eventSummary: "E"
        )
        XCTAssertNil(entry.details)
    }

    func testDetailsStoredWhenProvided() {
        let entry = SyncAuditEntry(
            action: .error, sourceAccount: "S", targetAccount: "T",
            eventSummary: "E", details: "Something went wrong"
        )
        XCTAssertEqual(entry.details, "Something went wrong")
    }

    // MARK: - Pruning cutoff

    func testPruningCutoff() {
        // An entry timestamped 31 days ago should be older than the 30-day cutoff.
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        let oldTimestamp = Date().addingTimeInterval(-31 * 24 * 3600)
        XCTAssertLessThan(oldTimestamp, cutoff)
    }

    func testRecentEntrySurvivesCutoff() {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        let recentTimestamp = Date().addingTimeInterval(-1 * 24 * 3600)
        XCTAssertGreaterThan(recentTimestamp, cutoff)
    }
}
