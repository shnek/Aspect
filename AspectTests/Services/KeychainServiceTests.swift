import XCTest
@testable import Aspect

/// Tests for KeychainService.
///
/// Each test uses a dedicated UUID so items do not collide with production data
/// or other tests running in parallel. All items are removed in tearDown.
final class KeychainServiceTests: XCTestCase {

    // MARK: - State

    private let service = KeychainService.shared
    private var testAccountID: UUID!

    // MARK: - Setup / Teardown

    override func setUp() {
        super.setUp()
        testAccountID = UUID()
    }

    override func tearDown() {
        super.tearDown()
        // Best-effort cleanup — ignore errors.
        try? service.deleteAllTokens(forAccount: testAccountID)
    }

    // MARK: - Save & Retrieve

    func testSaveAndRetrieveAccessToken() throws {
        try service.saveToken("access-abc", forAccount: testAccountID, tokenType: .accessToken)
        let retrieved = try service.getToken(forAccount: testAccountID, tokenType: .accessToken)
        XCTAssertEqual(retrieved, "access-abc")
    }

    func testSaveAndRetrieveRefreshToken() throws {
        try service.saveToken("refresh-xyz", forAccount: testAccountID, tokenType: .refreshToken)
        let retrieved = try service.getToken(forAccount: testAccountID, tokenType: .refreshToken)
        XCTAssertEqual(retrieved, "refresh-xyz")
    }

    // MARK: - Missing item

    func testTokenNotFoundReturnsNil() throws {
        let result = try service.getToken(forAccount: testAccountID, tokenType: .accessToken)
        XCTAssertNil(result)
    }

    // MARK: - Delete

    func testDeleteToken() throws {
        try service.saveToken("to-delete", forAccount: testAccountID, tokenType: .accessToken)
        try service.deleteToken(forAccount: testAccountID, tokenType: .accessToken)
        let result = try service.getToken(forAccount: testAccountID, tokenType: .accessToken)
        XCTAssertNil(result)
    }

    func testDeleteTokenOnNonExistentItemSucceeds() throws {
        // Deleting an item that was never saved must not throw.
        XCTAssertNoThrow(try service.deleteToken(forAccount: testAccountID, tokenType: .refreshToken))
    }

    func testDeleteAllTokens() throws {
        try service.saveToken("acc", forAccount: testAccountID, tokenType: .accessToken)
        try service.saveToken("ref", forAccount: testAccountID, tokenType: .refreshToken)
        try service.deleteAllTokens(forAccount: testAccountID)

        let access  = try service.getToken(forAccount: testAccountID, tokenType: .accessToken)
        let refresh = try service.getToken(forAccount: testAccountID, tokenType: .refreshToken)
        XCTAssertNil(access)
        XCTAssertNil(refresh)
    }

    // MARK: - Update

    func testUpdateExistingToken() throws {
        try service.saveToken("value-one", forAccount: testAccountID, tokenType: .accessToken)
        try service.saveToken("value-two", forAccount: testAccountID, tokenType: .accessToken)
        let result = try service.getToken(forAccount: testAccountID, tokenType: .accessToken)
        XCTAssertEqual(result, "value-two")
    }
}
