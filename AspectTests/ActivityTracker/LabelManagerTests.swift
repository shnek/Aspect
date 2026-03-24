import XCTest
import SwiftData
@testable import Aspect

@MainActor
final class LabelManagerTests: XCTestCase {

    // MARK: - State

    private var container: ModelContainer!
    private var context: ModelContext!
    private var manager: LabelManager!

    // MARK: - Setup / Teardown

    override func setUp() async throws {
        try await super.setUp()
        container = try TestContainer.make()
        context   = ModelContext(container)
        manager   = LabelManager(modelContext: context)
    }

    override func tearDown() async throws {
        manager   = nil
        context   = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func testNoRulesReturnsOther() {
        let label = manager.resolveLabel(bundleID: "com.any.app", windowTitle: "Anything")
        XCTAssertEqual(label, "Other")
    }

    func testBundleIDRuleMatchesApp() throws {
        let rule = LabelRule(label: "Development", matchType: .bundleID, matchValue: "com.apple.dt.xcode")
        context.insert(rule)
        try context.save()
        manager.invalidateCache()

        let label = manager.resolveLabel(bundleID: "com.apple.dt.Xcode", windowTitle: "")
        XCTAssertEqual(label, "Development")
    }

    func testWindowTitleRegexRule() throws {
        let rule = LabelRule(label: "Meetings", matchType: .windowTitleRegex, matchValue: ".*Zoom.*")
        context.insert(rule)
        try context.save()
        manager.invalidateCache()

        let label = manager.resolveLabel(bundleID: "us.zoom.xos", windowTitle: "Zoom Meeting")
        XCTAssertEqual(label, "Meetings")
    }

    func testHigherPriorityRuleWins() throws {
        // Both rules match the same bundle ID; higher priority should be returned.
        let lowRule = LabelRule(
            label: "Low", matchType: .bundleID, matchValue: "com.test.app", priority: 1
        )
        let highRule = LabelRule(
            label: "High", matchType: .bundleID, matchValue: "com.test.app", priority: 10
        )
        context.insert(lowRule)
        context.insert(highRule)
        try context.save()
        manager.invalidateCache()

        let label = manager.resolveLabel(bundleID: "com.test.app", windowTitle: "")
        XCTAssertEqual(label, "High")
    }

    func testCacheInvalidation() throws {
        // Insert a low-priority rule and resolve (populates cache).
        let rule1 = LabelRule(label: "LowPriority", matchType: .bundleID, matchValue: "com.test.app", priority: 1)
        context.insert(rule1)
        try context.save()
        manager.invalidateCache()
        _ = manager.resolveLabel(bundleID: "com.test.app", windowTitle: "") // warm cache

        // Insert a higher-priority rule, invalidate, resolve again.
        let rule2 = LabelRule(label: "HighPriority", matchType: .bundleID, matchValue: "com.test.app", priority: 99)
        context.insert(rule2)
        try context.save()
        manager.invalidateCache()

        let label = manager.resolveLabel(bundleID: "com.test.app", windowTitle: "")
        XCTAssertEqual(label, "HighPriority")
    }

    func testNoMatchFallsBackToOther() throws {
        let rule = LabelRule(label: "Specific", matchType: .bundleID, matchValue: "com.specific.app")
        context.insert(rule)
        try context.save()
        manager.invalidateCache()

        let label = manager.resolveLabel(bundleID: "com.other.app", windowTitle: "")
        XCTAssertEqual(label, "Other")
    }
}
