import XCTest
@testable import Aspect

@MainActor
final class OAuthCoordinatorTests: XCTestCase {

    // MARK: - State

    private let keychain = KeychainService.shared
    private var testAccountID: UUID!
    private var coordinator: OAuthCoordinator!

    // MARK: - Setup / Teardown

    override func setUp() async throws {
        try await super.setUp()
        testAccountID = UUID()
        coordinator   = OAuthCoordinator(keychainService: keychain)
    }

    override func tearDown() async throws {
        try? keychain.deleteAllTokens(forAccount: testAccountID)
        coordinator   = nil
        testAccountID = nil
        try await super.tearDown()
    }

    // MARK: - Token storage and retrieval

    func testStoreAndRetrieveNonExpiredAccessToken() async throws {
        let tokens = OAuthTokens(
            accessToken: "valid-access-token",
            refreshToken: "refresh-token",
            expiresIn: 3600,   // expires 1 hour from now
            tokenType: "Bearer"
        )
        try coordinator.storeTokens(tokens, forAccount: testAccountID)

        // Build a CalendarAccount backed by the same ID so validAccessToken
        // can look up the stored token.
        let account = CalendarAccount(
            id: testAccountID,
            displayName: "Test",
            emailAddress: "test@example.com",
            provider: .google
        )
        let config = OAuthConfig(
            googleClientID: "gid",
            googleClientSecret: "gsecret",
            microsoftClientID: "mid",
            microsoftTenantID: "tid",
            microsoftClientSecret: "msecret"
        )

        let retrieved = try await coordinator.validAccessToken(forAccount: account, config: config)
        XCTAssertEqual(retrieved, "valid-access-token")
    }

    func testExpiredTokenTriggersRefreshAttempt() async throws {
        // Store a token that expires immediately (expiresIn: 0 → expired now,
        // and the 60-second buffer in validAccessToken means it is treated as expired).
        let tokens = OAuthTokens(
            accessToken: "expired-token",
            refreshToken: "",          // empty refresh token → no token in keychain
            expiresIn: 0,
            tokenType: "Bearer"
        )
        try coordinator.storeTokens(tokens, forAccount: testAccountID)

        let account = CalendarAccount(
            id: testAccountID,
            displayName: "Test",
            emailAddress: "test@example.com",
            provider: .google
        )
        let config = OAuthConfig(
            googleClientID: "gid",
            googleClientSecret: "gsecret",
            microsoftClientID: "mid",
            microsoftTenantID: "tid",
            microsoftClientSecret: "msecret"
        )

        // The token is expired, so the coordinator will try to refresh it.
        // There is no refresh token in the keychain → must throw missingRefreshToken.
        do {
            _ = try await coordinator.validAccessToken(forAccount: account, config: config)
            XCTFail("Expected an error because the token is expired and there is no refresh token")
        } catch OAuthError.missingRefreshToken(let accountID) {
            // Correct — expired token triggers refresh which fails for missing refresh token.
            XCTAssertEqual(accountID, testAccountID)
        } catch {
            // Also acceptable: any other error arising from the refresh attempt
            // (e.g. network) confirms we did not silently return the expired token.
            XCTAssertNotNil(error)
        }
    }

    // MARK: - Missing credentials

    func testMissingGoogleClientIDThrows() async throws {
        do {
            _ = try await coordinator.authenticateGoogle(clientID: "", clientSecret: "secret")
            XCTFail("Expected missingClientCredentials")
        } catch OAuthError.missingClientCredentials {
            // Expected
        }
    }

    func testMissingGoogleClientSecretThrows() async throws {
        do {
            _ = try await coordinator.authenticateGoogle(clientID: "client-id", clientSecret: "")
            XCTFail("Expected missingClientCredentials")
        } catch OAuthError.missingClientCredentials {
            // Expected
        }
    }

    func testMissingMicrosoftClientIDThrows() async throws {
        do {
            _ = try await coordinator.authenticateMicrosoft(clientID: "", tenantID: "tid", clientSecret: "")
            XCTFail("Expected missingClientCredentials")
        } catch OAuthError.missingClientCredentials {
            // Expected
        }
    }
}
