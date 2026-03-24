import XCTest
@testable import Aspect

final class SyncedEventRecordTests: XCTestCase {

    // MARK: - compositeKey

    func testCompositeKeyFormat() {
        let originID  = UUID()
        let targetID  = UUID()
        let record = SyncedEventRecord(
            originAccountID: originID,
            originEventID: "evt-123",
            targetAccountID: targetID,
            targetEventID: "evt-456",
            eventFingerprint: "fp"
        )
        let expected = "\(originID):\("evt-123"):\(targetID)"
        XCTAssertEqual(record.compositeKey, expected)
    }

    // MARK: - eventIDPair

    func testEventIDPair() {
        let record = SyncedEventRecord(
            originAccountID: UUID(),
            originEventID: "origin-event",
            targetAccountID: UUID(),
            targetEventID: "target-event",
            eventFingerprint: "fp"
        )
        let pair = record.eventIDPair
        XCTAssertEqual(pair.originEventID, "origin-event")
        XCTAssertEqual(pair.targetEventID, "target-event")
    }

    // MARK: - Fingerprint

    func testFingerprintStored() {
        let record = SyncedEventRecord(
            originAccountID: UUID(),
            originEventID: "e1",
            targetAccountID: UUID(),
            targetEventID: "e2",
            eventFingerprint: "abc123hash"
        )
        XCTAssertEqual(record.eventFingerprint, "abc123hash")
    }

    func testDifferentFingerprintsDetectChange() {
        let originID = UUID()
        let targetID = UUID()
        let record1 = SyncedEventRecord(
            originAccountID: originID, originEventID: "e1",
            targetAccountID: targetID, targetEventID: "e2",
            eventFingerprint: "fingerprint-v1"
        )
        let record2 = SyncedEventRecord(
            originAccountID: originID, originEventID: "e1",
            targetAccountID: targetID, targetEventID: "e2",
            eventFingerprint: "fingerprint-v2"
        )
        XCTAssertNotEqual(record1.eventFingerprint, record2.eventFingerprint)
    }
}
