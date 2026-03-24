import XCTest
@testable import Aspect

@MainActor
final class IdleDetectorTests: XCTestCase {

    // MARK: - Setup / Teardown

    override func setUp() {
        super.setUp()
        // Remove any lingering UserDefaults value so the @AppStorage default is used.
        UserDefaults.standard.removeObject(forKey: "idleThreshold")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "idleThreshold")
        super.tearDown()
    }

    // MARK: - Tests

    func testDefaultThresholdIs300() {
        let detector = IdleDetector()
        XCTAssertEqual(detector.idleThresholdSeconds, 300)
    }

    func testInitialStateIsNotIdle() {
        let detector = IdleDetector()
        XCTAssertFalse(detector.isIdle)
    }

    func testStartAndStopDoesNotCrash() {
        let detector = IdleDetector()
        detector.start()
        detector.stop()
        // After stop(), isIdle must be reset to false.
        XCTAssertFalse(detector.isIdle)
    }

    func testDoubleStartIsNoOp() {
        // Calling start() twice must not crash or spawn duplicate tasks.
        let detector = IdleDetector()
        detector.start()
        detector.start() // should be a no-op
        detector.stop()
        XCTAssertFalse(detector.isIdle)
    }
}
