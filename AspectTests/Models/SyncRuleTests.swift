import XCTest
@testable import Aspect

final class SyncRuleTests: XCTestCase {

    // MARK: - isEffective

    func testIsEffectiveTrueForFullCopy() {
        let rule = SyncRule(
            sourceAccountID: UUID(), targetAccountID: UUID(),
            copyType: .full, isEnabled: true
        )
        XCTAssertTrue(rule.isEffective)
    }

    func testIsEffectiveTrueForBusyCopy() {
        let rule = SyncRule(
            sourceAccountID: UUID(), targetAccountID: UUID(),
            copyType: .busy, isEnabled: true
        )
        XCTAssertTrue(rule.isEffective)
    }

    func testIsEffectiveFalseForNoneCopy() {
        let rule = SyncRule(
            sourceAccountID: UUID(), targetAccountID: UUID(),
            copyType: .none, isEnabled: true
        )
        XCTAssertFalse(rule.isEffective)
    }

    func testIsEffectiveFalseWhenDisabled() {
        let rule = SyncRule(
            sourceAccountID: UUID(), targetAccountID: UUID(),
            copyType: .full, isEnabled: false
        )
        XCTAssertFalse(rule.isEffective)
    }

    // MARK: - CopyType.displayName

    func testCopyTypeDisplayNames() {
        for copyType in CopyType.allCases {
            XCTAssertFalse(
                copyType.displayName.isEmpty,
                "\(copyType) must have a non-empty displayName"
            )
        }
    }
}
