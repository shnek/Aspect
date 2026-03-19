import Foundation
import AuthenticationServices
import CryptoKit
import Network
import AppKit

// MARK: - OAuthTokens

/// Decoded token response from an OAuth 2.0 token endpoint.
struct OAuthTokens: Sendable {
    let accessToken: String
    let refreshToken: String
    /// Lifetime in seconds as reported by the server.
    let expiresIn: TimeInterval
    let tokenType: String
}

// MARK: - OAuthConfig

/// Runtime copy of client credentials used for a specific OAuth flow.
struct OAuthConfig: Sendable {
    let googleClientID: String
    let googleClientSecret: String
    let microsoftClientID: String
    let microsoftTenantID: String
    let microsoftClientSecret: String

    /// Convenience initialiser that reads from the static `OAuthConfiguration`.
    static var fromStatic: OAuthConfig {
        OAuthConfig(
            googleClientID: OAuthConfiguration.googleClientID,
            googleClientSecret: OAuthConfiguration.googleClientSecret,
            microsoftClientID: OAuthConfiguration.microsoftClientID,
            microsoftTenantID: OAuthConfiguration.microsoftTenantID,
            microsoftClientSecret: OAuthConfiguration.microsoftClientSecret
        )
    }
}

// MARK: - OAuthError

enum OAuthError: LocalizedError {
    case missingClientCredentials
    case userCancelled
    case noAuthorizationCode
    case invalidTokenResponse
    case missingRefreshToken(accountID: UUID)
    case tokenExchangeFailed(underlying: Error)
    case localServerFailed
    case timeout
    case authorizationFailed(description: String)

    var errorDescription: String? {
        switch self {
        case .missingClientCredentials:
            return "OAuth client credentials are not configured. Fill in OAuthConfiguration.swift."
        case .userCancelled:
            return "Authentication was cancelled."
        case .noAuthorizationCode:
            return "The authorization server did not return an authorization code."
        case .invalidTokenResponse:
            return "The token response was missing required fields."
        case .missingRefreshToken(let id):
            return "No refresh token stored for account \(id.uuidString)."
        case .tokenExchangeFailed(let underlying):
            return "Token exchange failed: \(underlying.localizedDescription)"
        case .localServerFailed:
            return "Failed to start local HTTP server for OAuth callback."
        case .timeout:
            return "OAuth login timed out."
        case .authorizationFailed(let description):
            return "Authorization failed: \(description)"
        }
    }
}

// MARK: - StoredToken

/// Codable envelope persisted as JSON in the Keychain alongside an access token.
/// Keeping expiry here avoids a separate UserDefaults entry and ensures the
/// two values stay in sync even if the Keychain item is migrated or restored.
private struct StoredToken: Codable {
    let token: String
    let expiresAt: Date
}

// MARK: - PKCEPair

/// PKCE (RFC 7636) code-verifier / code-challenge pair for S256 method.
private struct PKCEPair {
    let verifier: String   // sent to token endpoint
    let challenge: String  // sent to authorisation endpoint (BASE64URL(SHA256(verifier)))
}

// MARK: - TokenRefreshActor

/// Serialises concurrent token-refresh requests for the same account so only
/// one network call is made regardless of how many callers race.
///
/// The defer-based original had a race: defer fires when the *first* awaiter
/// resumes, which could allow a new caller to start a second refresh while
/// other awaiters are still consuming the first task's value. Explicit removal
/// after awaiting avoids that window.
private actor TokenRefreshActor {

    private var inFlight: [UUID: Task<String, Error>] = [:]

    func refresh(
        accountID: UUID,
        work: @Sendable @escaping () async throws -> String
    ) async throws -> String {
        if let existing = inFlight[accountID] {
            return try await existing.value
        }
        let task = Task { try await work() }
        inFlight[accountID] = task
        do {
            let result = try await task.value
            inFlight.removeValue(forKey: accountID)
            return result
        } catch {
            inFlight.removeValue(forKey: accountID)
            throw error
        }
    }
}

// MARK: - OAuthCoordinator

/// Manages the full OAuth 2.0 lifecycle for Google Calendar and Microsoft
/// Graph: initial browser-based authorisation, token exchange, secure storage,
/// and transparent refresh when an access token has expired.
///
/// PKCE (S256) is applied to both flows. Access-token expiry is stored inside
/// the Keychain entry rather than UserDefaults so the two values remain
/// atomically coupled.
///
/// Marked `@MainActor` because `ASWebAuthenticationSession` must be presented
/// from the main thread and the coordinator is treated as UI-adjacent state.
@MainActor
@Observable
final class OAuthCoordinator {

    // MARK: - Dependencies

    private let keychainService: KeychainService
    private let refreshActor = TokenRefreshActor()

    // MARK: - Init

    init(keychainService: KeychainService = .shared) {
        self.keychainService = keychainService
    }

    // MARK: - Public: Initial Authentication

    /// Launches the Google OAuth browser flow and returns the resulting tokens.
    ///
    /// The caller is responsible for persisting the returned tokens and creating
    /// the `CalendarAccount` in SwiftData.
    func authenticateGoogle(clientID: String, clientSecret: String) async throws -> OAuthTokens {
        guard !clientID.isEmpty, !clientSecret.isEmpty else {
            throw OAuthError.missingClientCredentials
        }

        let pkce = makePKCEPair()
        let (code, loopbackRedirectURI) = try await presentGoogleBrowserFlow { redirectURI in
            self.googleAuthURL(clientID: clientID, pkce: pkce, redirectURI: redirectURI)
        }

        return try await exchangeCodeForTokens(
            code: code,
            tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
            clientID: clientID,
            clientSecret: clientSecret,
            redirectURI: loopbackRedirectURI,
            codeVerifier: pkce.verifier
        )
    }

    /// Launches the Microsoft OAuth browser flow and returns the resulting tokens.
    ///
    /// Pass `clientSecret` when the Azure app registration is confidential.
    /// Leave it empty when registered as a public client ("Allow public client
    /// flows" enabled in the Azure portal) — the secret is omitted from the
    /// token request in that case.
    func authenticateMicrosoft(clientID: String, tenantID: String, clientSecret: String) async throws -> OAuthTokens {
        guard !clientID.isEmpty else {
            throw OAuthError.missingClientCredentials
        }

        let pkce = makePKCEPair()
        let code = try await presentBrowserFlow(
            authURL: microsoftAuthURL(clientID: clientID, tenantID: tenantID, pkce: pkce),
            callbackScheme: "aspect"
        )

        return try await exchangeCodeForTokens(
            code: code,
            tokenURL: microsoftTokenURL(tenantID: tenantID),
            clientID: clientID,
            clientSecret: clientSecret.isEmpty ? nil : clientSecret,
            codeVerifier: pkce.verifier
        )
    }

    // MARK: - Public: Token Refresh

    /// Returns a refreshed Google access token, serialising concurrent callers
    /// for the same account so only one network round-trip is made.
    func refreshGoogleToken(
        forAccount accountID: UUID,
        clientID: String,
        clientSecret: String
    ) async throws -> String {
        try await refreshActor.refresh(accountID: accountID) {
            guard let refreshToken = try self.keychainService.getToken(
                forAccount: accountID,
                tokenType: .refreshToken
            ) else {
                throw OAuthError.missingRefreshToken(accountID: accountID)
            }

            let tokens = try await self.refreshAccessToken(
                refreshToken: refreshToken,
                tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
                clientID: clientID,
                clientSecret: clientSecret
            )
            try await self.storeTokens(tokens, forAccount: accountID)
            return tokens.accessToken
        }
    }

    /// Returns a refreshed Microsoft access token, serialising concurrent
    /// callers for the same account.
    func refreshMicrosoftToken(
        forAccount accountID: UUID,
        clientID: String,
        tenantID: String,
        clientSecret: String
    ) async throws -> String {
        try await refreshActor.refresh(accountID: accountID) {
            guard let refreshToken = try self.keychainService.getToken(
                forAccount: accountID,
                tokenType: .refreshToken
            ) else {
                throw OAuthError.missingRefreshToken(accountID: accountID)
            }

            let tokens = try await self.refreshAccessToken(
                refreshToken: refreshToken,
                tokenURL: self.microsoftTokenURL(tenantID: tenantID),
                clientID: clientID,
                clientSecret: clientSecret.isEmpty ? nil : clientSecret
            )
            try await self.storeTokens(tokens, forAccount: accountID)
            return tokens.accessToken
        }
    }

    // MARK: - Public: Token Storage

    /// Persists access and refresh tokens in the Keychain.
    ///
    /// The access token is stored as a JSON-encoded `StoredToken` that
    /// bundles the expiry timestamp so the two values travel together.
    ///
    /// The refresh token is only written when non-empty. Google's token
    /// endpoint omits `refresh_token` on refresh responses; skipping the
    /// write preserves the original refresh token already in the Keychain.
    func storeTokens(_ tokens: OAuthTokens, forAccount accountID: UUID) throws {
        let stored = StoredToken(
            token: tokens.accessToken,
            expiresAt: Date().addingTimeInterval(tokens.expiresIn)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let jsonData = try encoder.encode(stored)
        guard let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw OAuthError.invalidTokenResponse
        }
        try keychainService.saveToken(
            jsonString,
            forAccount: accountID,
            tokenType: .accessToken
        )
        if !tokens.refreshToken.isEmpty {
            try keychainService.saveToken(
                tokens.refreshToken,
                forAccount: accountID,
                tokenType: .refreshToken
            )
        }
    }

    // MARK: - Public: Get Valid Access Token

    /// Returns a valid access token for `account`, refreshing it transparently
    /// if the stored expiry indicates it has expired (with a 60-second buffer).
    ///
    /// Expiry is read from the same Keychain entry as the token (via the
    /// `StoredToken` envelope) rather than from UserDefaults.
    func validAccessToken(forAccount account: CalendarAccount, config: OAuthConfig) async throws -> String {
        if let rawJSON = try keychainService.getToken(forAccount: account.id, tokenType: .accessToken),
           let stored = decodeStoredToken(rawJSON),
           Date() < stored.expiresAt.addingTimeInterval(-60) {
            return stored.token
        }

        switch account.provider {
        case .google:
            return try await refreshGoogleToken(
                forAccount: account.id,
                clientID: config.googleClientID,
                clientSecret: config.googleClientSecret
            )
        case .microsoft:
            return try await refreshMicrosoftToken(
                forAccount: account.id,
                clientID: config.microsoftClientID,
                tenantID: config.microsoftTenantID,
                clientSecret: config.microsoftClientSecret
            )
        }
    }

    /// Snapshot-based overload used by `SyncEngine`'s parallel fetch tasks,
    /// where passing a `CalendarAccount` across actor boundaries is not permitted.
    func validAccessToken(forSnapshot snapshot: AccountSnapshot, config: OAuthConfig) async throws -> String {
        if let rawJSON = try keychainService.getToken(forAccount: snapshot.id, tokenType: .accessToken),
           let stored = decodeStoredToken(rawJSON),
           Date() < stored.expiresAt.addingTimeInterval(-60) {
            return stored.token
        }

        switch snapshot.provider {
        case .google:
            return try await refreshGoogleToken(
                forAccount: snapshot.id,
                clientID: config.googleClientID,
                clientSecret: config.googleClientSecret
            )
        case .microsoft:
            return try await refreshMicrosoftToken(
                forAccount: snapshot.id,
                clientID: config.microsoftClientID,
                tenantID: config.microsoftTenantID,
                clientSecret: config.microsoftClientSecret
            )
        }
    }

    // MARK: - Private: Browser Flow

    /// Starts a temporary loopback HTTP server on an ephemeral port, opens the
    /// Google auth URL (built by `makeAuthURL` once the port is known) in the
    /// default browser, waits for the OAuth callback, and returns the
    /// authorization code together with the loopback redirect URI that was used.
    ///
    /// Google's Desktop app policy forbids custom URI schemes and requires
    /// `http://127.0.0.1:<port>` redirect URIs. Any ephemeral port is accepted
    /// without prior registration in Google Cloud Console.
    private func presentGoogleBrowserFlow(
        makeAuthURL: @Sendable @escaping (String) -> URL
    ) async throws -> (code: String, redirectURI: String) {
        // Use a single continuation that is resumed exactly once. The
        // continuation pointer is captured in NW callbacks which run on a
        // private DispatchQueue, so we protect it with a lock.
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<(code: String, redirectURI: String), Error>?

            func set(_ c: CheckedContinuation<(code: String, redirectURI: String), Error>) {
                lock.withLock { continuation = c }
            }

            func resume(returning value: (code: String, redirectURI: String)) {
                lock.withLock {
                    guard continuation != nil else { return }
                    continuation?.resume(returning: value)
                    continuation = nil
                }
            }

            func resume(throwing error: Error) {
                lock.withLock {
                    guard continuation != nil else { return }
                    continuation?.resume(throwing: error)
                    continuation = nil
                }
            }
        }

        let once = Once()

        // NWListener, NWConnection, watchdog, and capturedRedirectURI all live
        // outside the continuation so the task-cancellation handler and NW
        // callbacks (which run on a private DispatchQueue) can share them safely.
        // NSLock protects the mutable fields; @unchecked Sendable opts the class
        // out of Swift 6's Sendable checking (we enforce safety manually).
        final class ServerState: @unchecked Sendable {
            private let lock = NSLock()
            var listener: NWListener?
            var connection: NWConnection?
            private var _watchdog: DispatchWorkItem?
            private var _redirectURI: String?

            var watchdog: DispatchWorkItem? {
                get { lock.withLock { _watchdog } }
                set { lock.withLock { _watchdog = newValue } }
            }

            var capturedRedirectURI: String? {
                get { lock.withLock { _redirectURI } }
                set { lock.withLock { _redirectURI = newValue } }
            }
        }
        let state = ServerState()

        let queue = DispatchQueue(label: "com.aspect.app.oauth.loopback")

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                once.set(continuation)

                // Build the listener on an ephemeral TCP port on loopback.
                // requiredLocalEndpoint must be set on NWParameters *before* the
                // listener is created — NWListener binds at init time.
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = NWEndpoint.hostPort(
                    host: NWEndpoint.Host("127.0.0.1"),
                    port: .any
                )
                guard let listener = try? NWListener(using: params) else {
                    once.resume(throwing: OAuthError.localServerFailed)
                    return
                }
                state.listener = listener

                // 60-second watchdog — stored in ServerState so both NW handlers
                // can cancel it without capturing a non-Sendable local var.
                state.watchdog = DispatchWorkItem {
                    listener.cancel()
                    once.resume(throwing: OAuthError.timeout)
                }
                queue.asyncAfter(deadline: .now() + 60, execute: state.watchdog!)

                listener.stateUpdateHandler = { listenerState in
                    switch listenerState {
                    case .failed, .cancelled:
                        state.watchdog?.cancel()
                        once.resume(throwing: OAuthError.localServerFailed)
                    case .ready:
                        guard let port = listener.port?.rawValue else {
                            state.watchdog?.cancel()
                            listener.cancel()
                            once.resume(throwing: OAuthError.localServerFailed)
                            return
                        }
                        // Store through the lock-protected property so
                        // newConnectionHandler reads a consistent value.
                        state.capturedRedirectURI = OAuthConfiguration.googleRedirectURI(port: port)
                        let authURL = makeAuthURL(state.capturedRedirectURI!)
                        // Open in the default browser — must hop to main thread
                        // because NSWorkspace is not actor-isolated here.
                        DispatchQueue.main.async {
                            NSWorkspace.shared.open(authURL)
                        }
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { connection in
                    guard let redirectURI = state.capturedRedirectURI else {
                        state.watchdog?.cancel()
                        listener.cancel()
                        once.resume(throwing: OAuthError.localServerFailed)
                        return
                    }
                    state.connection = connection
                    // Stop accepting further connections immediately.
                    listener.cancel()
                    state.watchdog?.cancel()

                    connection.start(queue: queue)
                    // Read enough bytes to parse the GET request line.
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                        // Parse the request line: "GET /?code=...&... HTTP/1.1"
                        guard
                            let data,
                            let requestText = String(data: data, encoding: .utf8),
                            let requestLine = requestText.components(separatedBy: "\r\n").first,
                            let pathStart = requestLine.range(of: " ")?.upperBound,
                            let pathEnd = requestLine.range(of: " ", range: pathStart..<requestLine.endIndex)?.lowerBound
                        else {
                            connection.cancel()
                            once.resume(throwing: OAuthError.noAuthorizationCode)
                            return
                        }

                        let path = String(requestLine[pathStart..<pathEnd])
                        // Reconstruct a URL to leverage URLComponents query parsing.
                        guard
                            let url = URL(string: "http://127.0.0.1\(path)"),
                            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                        else {
                            connection.cancel()
                            once.resume(throwing: OAuthError.noAuthorizationCode)
                            return
                        }

                        // Check for an OAuth error response from Google before
                        // looking for a code (fix #4).
                        if let errorParam = components.queryItems?.first(where: { $0.name == "error" })?.value {
                            let errorDescription = components.queryItems?
                                .first(where: { $0.name == "error_description" })?.value
                                ?? errorParam
                            connection.cancel()
                            once.resume(throwing: OAuthError.authorizationFailed(description: errorDescription))
                            return
                        }

                        guard let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
                            connection.cancel()
                            once.resume(throwing: OAuthError.noAuthorizationCode)
                            return
                        }

                        // Send the response fire-and-forget. Resume the continuation
                        // immediately after — we already have the auth code and cannot
                        // block on the browser closing the connection.
                        let body = """
                            <!DOCTYPE html>
                            <html>
                            <head><meta charset="utf-8"><title>Authentication Successful</title></head>
                            <body style="font-family:sans-serif;text-align:center;padding-top:60px">
                            <h2>Authentication successful.</h2>
                            <p>You may close this tab and return to Aspect.</p>
                            </body>
                            </html>
                            """
                        let response =
                            "HTTP/1.1 200 OK\r\n" +
                            "Content-Type: text/html; charset=utf-8\r\n" +
                            "Content-Length: \(body.utf8.count)\r\n" +
                            "Connection: close\r\n\r\n" +
                            body
                        let responseData = Data(response.utf8)
                        connection.send(content: responseData, completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                        once.resume(returning: (code: code, redirectURI: redirectURI))
                    }
                }

                listener.start(queue: queue)
            }
        } onCancel: {
            state.listener?.cancel()
            state.connection?.cancel()
            once.resume(throwing: CancellationError())
        }
    }

    /// Presents an `ASWebAuthenticationSession` in ephemeral mode (no shared
    /// cookie store) and returns the authorisation code from the callback URL.
    private func presentBrowserFlow(authURL: URL, callbackScheme: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: callbackScheme
            ) { callbackURL, error in
                if let error {
                    let asError = error as? ASWebAuthenticationSessionError
                    if asError?.code == .canceledLogin {
                        continuation.resume(throwing: OAuthError.userCancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }

                guard
                    let callbackURL,
                    let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                    let code = components.queryItems?.first(where: { $0.name == "code" })?.value
                else {
                    continuation.resume(throwing: OAuthError.noAuthorizationCode)
                    return
                }

                continuation.resume(returning: code)
            }

            session.presentationContextProvider = ASPresentationAnchorProvider.shared
            // Ephemeral mode: no shared cookie/session state between OAuth flows.
            // Each sign-in gets a clean browser context, preventing accidental
            // account cross-contamination when adding multiple accounts.
            session.prefersEphemeralWebBrowserSession = true
            session.start()
        }
    }

    // MARK: - Private: Token Exchange

    private func exchangeCodeForTokens(
        code: String,
        tokenURL: URL,
        clientID: String,
        clientSecret: String?,
        redirectURI: String = OAuthConfiguration.redirectURI,
        codeVerifier: String
    ) async throws -> OAuthTokens {
        var params: [String: String] = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": codeVerifier,
        ]
        if let secret = clientSecret {
            params["client_secret"] = secret
        }

        return try await postTokenRequest(to: tokenURL, params: params)
    }

    private func refreshAccessToken(
        refreshToken: String,
        tokenURL: URL,
        clientID: String,
        clientSecret: String?
    ) async throws -> OAuthTokens {
        var params: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID,
        ]
        if let secret = clientSecret {
            params["client_secret"] = secret
        }

        return try await postTokenRequest(to: tokenURL, params: params)
    }

    private func postTokenRequest(to url: URL, params: [String: String]) async throws -> OAuthTokens {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = params
            .map { k, v in "\(urlEncoded(k))=\(urlEncoded(v))" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw OAuthError.tokenExchangeFailed(underlying: error)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? "<empty>"
            throw OAuthError.tokenExchangeFailed(
                underlying: NSError(
                    domain: "OAuthCoordinator",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(body)"]
                )
            )
        }

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let accessToken = json["access_token"] as? String,
            let expiresIn = json["expires_in"] as? TimeInterval
        else {
            throw OAuthError.invalidTokenResponse
        }

        // Microsoft returns a new refresh token on each refresh; Google may not.
        // Fall back to keeping the previously stored refresh token when absent
        // (callers must ensure one exists before calling this path).
        let refreshToken = json["refresh_token"] as? String ?? ""
        let tokenType = json["token_type"] as? String ?? "Bearer"

        return OAuthTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresIn: expiresIn,
            tokenType: tokenType
        )
    }

    // MARK: - Private: URL Builders

    nonisolated private func googleAuthURL(clientID: String, pkce: PKCEPair, redirectURI: String) -> URL {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: OAuthConfiguration.googleScopes.joined(separator: " ")),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return components.url!
    }

    private func microsoftAuthURL(clientID: String, tenantID: String, pkce: PKCEPair) -> URL {
        var components = URLComponents(
            string: "https://login.microsoftonline.com/\(tenantID)/oauth2/v2.0/authorize"
        )!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: OAuthConfiguration.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: OAuthConfiguration.microsoftScopes.joined(separator: " ")),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return components.url!
    }

    private func microsoftTokenURL(tenantID: String) -> URL {
        URL(string: "https://login.microsoftonline.com/\(tenantID)/oauth2/v2.0/token")!
    }

    // MARK: - Private: PKCE

    /// Generates a PKCE code-verifier / code-challenge pair using S256.
    ///
    /// The verifier is 32 random bytes, base64url-encoded (no padding).
    /// The challenge is BASE64URL(SHA-256(ASCII(verifier))) per RFC 7636 §4.2.
    private func makePKCEPair() -> PKCEPair {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = Data(bytes).base64URLEncodedString()
        let challengeData = Data(SHA256.hash(data: Data(verifier.utf8)))
        let challenge = challengeData.base64URLEncodedString()
        return PKCEPair(verifier: verifier, challenge: challenge)
    }

    // MARK: - Private: StoredToken helpers

    private func decodeStoredToken(_ json: String) -> StoredToken? {
        guard let data = json.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(StoredToken.self, from: data)
    }

    // MARK: - Private: Utilities

    private func urlEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? value
    }
}

// MARK: - CharacterSet + URL query value

private extension CharacterSet {
    /// Characters allowed in a URL query parameter value (excludes `&`, `=`, `+`).
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+")
        return set
    }()
}

// MARK: - Data + base64url

private extension Data {
    /// Base64URL encoding without padding (RFC 4648 §5, RFC 7636 §4.1).
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - ASPresentationAnchorProvider

/// Provides the key window as the presentation anchor for
/// `ASWebAuthenticationSession`. A singleton avoids needing to pass
/// the coordinator as a delegate everywhere.
private final class ASPresentationAnchorProvider: NSObject,
                                                   ASWebAuthenticationPresentationContextProviding {
    static let shared = ASPresentationAnchorProvider()

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }
}
