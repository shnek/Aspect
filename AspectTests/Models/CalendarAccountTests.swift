import XCTest
@testable import Aspect

final class CalendarAccountTests: XCTestCase {

    // MARK: - compositeKey

    func testCompositeKeyFormat() {
        let account = CalendarAccount(
            displayName: "Test", emailAddress: "user@example.com", provider: .google
        )
        XCTAssertEqual(account.compositeKey, "google:user@example.com")
    }

    func testCompositeKeyUsesProviderRawValue() {
        let msAccount = CalendarAccount(
            displayName: "MS", emailAddress: "user@contoso.com", provider: .microsoft
        )
        XCTAssertTrue(msAccount.compositeKey.hasPrefix("microsoft:"))
    }

    // MARK: - keychainServiceName

    func testKeychainServiceNameFormat() {
        let account = CalendarAccount(
            displayName: "Test", emailAddress: "user@example.com", provider: .google
        )
        let name = account.keychainServiceName
        XCTAssertTrue(name.contains("com.aspect.app.oauth"), "Must contain base service prefix")
        XCTAssertTrue(name.contains("google"), "Must contain provider name")
        XCTAssertTrue(name.contains(account.id.uuidString), "Must contain account UUID")
    }

    // MARK: - supportsIncrementalSync

    func testSupportsIncrementalSyncFalseByDefault() {
        let account = CalendarAccount(
            displayName: "Test", emailAddress: "user@example.com", provider: .google
        )
        XCTAssertFalse(account.supportsIncrementalSync)
    }

    func testSupportsIncrementalSyncTrueWithToken() {
        let account = CalendarAccount(
            displayName: "Test", emailAddress: "user@example.com",
            provider: .google, syncToken: "some-sync-token"
        )
        XCTAssertTrue(account.supportsIncrementalSync)
    }

    // MARK: - CalendarProvider.displayName

    func testCalendarProviderDisplayNames() {
        for provider in CalendarProvider.allCases {
            XCTAssertFalse(
                provider.displayName.isEmpty,
                "\(provider) must have a non-empty displayName"
            )
        }
    }
}
