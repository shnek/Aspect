import XCTest
@testable import Aspect

@MainActor
final class WindowObserverTests: XCTestCase {

    // MARK: - Tests

    func testInitialCurrentAppIsNil() {
        let observer = WindowObserver()
        // Before start() is called, there is no recorded app.
        XCTAssertNil(observer.currentApp)
    }

    func testAppInfoEquality() {
        let info1 = WindowObserver.AppInfo(
            bundleID: "com.test.app", appName: "TestApp", windowTitle: "Window"
        )
        let info2 = WindowObserver.AppInfo(
            bundleID: "com.test.app", appName: "TestApp", windowTitle: "Window"
        )
        XCTAssertEqual(info1, info2)
    }

    func testAppInfoInequalityOnBundleID() {
        let info1 = WindowObserver.AppInfo(
            bundleID: "com.test.app", appName: "TestApp", windowTitle: "Window"
        )
        let info2 = WindowObserver.AppInfo(
            bundleID: "com.other.app", appName: "TestApp", windowTitle: "Window"
        )
        XCTAssertNotEqual(info1, info2)
    }

    func testAppInfoInequalityOnWindowTitle() {
        let info1 = WindowObserver.AppInfo(
            bundleID: "com.test.app", appName: "TestApp", windowTitle: "Window A"
        )
        let info2 = WindowObserver.AppInfo(
            bundleID: "com.test.app", appName: "TestApp", windowTitle: "Window B"
        )
        XCTAssertNotEqual(info1, info2)
    }

    func testStopAfterNeverStartedDoesNotCrash() {
        let observer = WindowObserver()
        // stop() without a prior start() must not crash.
        observer.stop()
        XCTAssertNil(observer.currentApp)
    }
}
