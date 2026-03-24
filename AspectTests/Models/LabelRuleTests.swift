import XCTest
@testable import Aspect

final class LabelRuleTests: XCTestCase {

    // MARK: - bundleID matching

    func testBundleIDMatchCaseInsensitive() {
        let rule = LabelRule(label: "Work", matchType: .bundleID, matchValue: "com.apple.xcode")
        XCTAssertTrue(rule.matches(bundleID: "com.Apple.Xcode", windowTitle: ""))
        XCTAssertTrue(rule.matches(bundleID: "COM.APPLE.XCODE", windowTitle: ""))
    }

    func testBundleIDNoMatch() {
        let rule = LabelRule(label: "Work", matchType: .bundleID, matchValue: "com.apple.xcode")
        XCTAssertFalse(rule.matches(bundleID: "com.google.chrome", windowTitle: ""))
    }

    // MARK: - windowTitleRegex matching

    func testWindowTitleRegexMatch() {
        let rule = LabelRule(label: "PR Review", matchType: .windowTitleRegex, matchValue: ".*Pull Request.*")
        XCTAssertTrue(rule.matches(bundleID: "com.any.app", windowTitle: "Review Pull Request #42"))
    }

    func testWindowTitleRegexNoMatch() {
        let rule = LabelRule(label: "PR Review", matchType: .windowTitleRegex, matchValue: ".*Pull Request.*")
        XCTAssertFalse(rule.matches(bundleID: "com.any.app", windowTitle: "Daily standup"))
    }

    func testWindowTitleRegexScopedToApp() {
        let rule = LabelRule(
            label: "Docs",
            matchType: .windowTitleRegex,
            matchValue: ".*Google Docs.*",
            appBundleID: "com.google.chrome"
        )
        // Wrong bundle ID — rule should not fire.
        XCTAssertFalse(rule.matches(bundleID: "com.apple.safari", windowTitle: "Google Docs - My file"))
    }

    func testWindowTitleRegexScopedMatchesCorrectApp() {
        let rule = LabelRule(
            label: "Docs",
            matchType: .windowTitleRegex,
            matchValue: ".*Google Docs.*",
            appBundleID: "com.google.chrome"
        )
        XCTAssertTrue(rule.matches(bundleID: "com.google.chrome", windowTitle: "Google Docs - My file"))
    }

    func testInvalidRegexReturnsFalse() {
        // An unbalanced `[` is an invalid regex pattern.
        let rule = LabelRule(label: "Bad", matchType: .windowTitleRegex, matchValue: "[invalid")
        XCTAssertFalse(rule.matches(bundleID: "com.any.app", windowTitle: "anything"))
    }
}
