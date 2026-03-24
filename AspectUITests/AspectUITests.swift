import XCTest

/// Smoke-test suite for the Aspect menu bar application.
///
/// Aspect runs as an accessory (menu bar) app with no main window, so
/// standard XCUITest window-level assertions are not available. These tests
/// verify the app launches cleanly and does not crash on startup.
final class AspectUITests: XCTestCase {

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Tests

    /// Verifies that the app launches without crashing.
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        // A menu bar app transitions to .runningForeground during launch.
        XCTAssertEqual(app.state, .runningForeground)
        app.terminate()
    }
}
