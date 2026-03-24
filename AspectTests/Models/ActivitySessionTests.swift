import XCTest
@testable import Aspect

final class ActivitySessionTests: XCTestCase {

    // MARK: - Init

    func testInitDefaults() {
        let session = ActivitySession(appBundleID: "com.test.app", appName: "TestApp")
        XCTAssertEqual(session.label, "Other")
        XCTAssertFalse(session.isIdle)
        XCTAssertTrue(session.isActive)
        XCTAssertNil(session.endTime)
        XCTAssertEqual(session.durationSeconds, 0)
    }

    // MARK: - end()

    func testEndRecordsDurationAndEndTime() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let end   = Date(timeIntervalSinceReferenceDate: 120)
        let session = ActivitySession(
            appBundleID: "com.test.app",
            appName: "TestApp",
            startTime: start
        )
        session.end(at: end)
        XCTAssertEqual(session.durationSeconds, 120, accuracy: 0.001)
        XCTAssertEqual(session.endTime, end)
        XCTAssertFalse(session.isActive)
    }

    func testEndIsIdempotent() {
        let start  = Date(timeIntervalSinceReferenceDate: 0)
        let first  = Date(timeIntervalSinceReferenceDate: 60)
        let second = Date(timeIntervalSinceReferenceDate: 200)
        let session = ActivitySession(appBundleID: "com.test.app", appName: "TestApp", startTime: start)
        session.end(at: first)
        session.end(at: second)
        // endTime and duration should reflect the first call only.
        XCTAssertEqual(session.endTime, first)
        XCTAssertEqual(session.durationSeconds, 60, accuracy: 0.001)
    }

    // MARK: - effectiveDuration

    func testEffectiveDurationBeforeEnd() {
        let session = ActivitySession(
            appBundleID: "com.test.app",
            appName: "TestApp",
            startTime: Date().addingTimeInterval(-10)
        )
        XCTAssertGreaterThan(session.effectiveDuration, 0)
    }

    func testEffectiveDurationAfterEnd() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let end   = Date(timeIntervalSinceReferenceDate: 90)
        let session = ActivitySession(
            appBundleID: "com.test.app",
            appName: "TestApp",
            startTime: start
        )
        session.end(at: end)
        XCTAssertEqual(session.effectiveDuration, session.durationSeconds, accuracy: 0.001)
    }
}
