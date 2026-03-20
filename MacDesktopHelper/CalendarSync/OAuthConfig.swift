import Foundation

// MARK: - OAuthConfiguration

/// Static OAuth client configuration.
///
/// Register your own OAuth applications and fill in the placeholder values:
///   - Google: https://console.cloud.google.com/
///   - Microsoft: https://portal.azure.com/ (Azure AD / Entra ID)
///
/// Google uses a loopback redirect URI (`http://127.0.0.1:<port>`) — no
/// registration needed in the Google Cloud Console for Desktop app clients.
/// Microsoft uses the custom URI scheme `aspect://oauth/callback`
/// which must be registered in the Azure portal and Info.plist URL Types.
enum OAuthConfiguration {

    // MARK: - Google

    /// OAuth 2.0 Client ID from Google Cloud Console.
    /// Injected at build time via Config/Secrets.xcconfig → Info.plist key `GoogleClientID`.
    static let googleClientID: String = {
        Bundle.main.infoDictionary?["GoogleClientID"] as? String ?? ""
    }()

    /// OAuth 2.0 Client Secret from Google Cloud Console.
    /// Injected at build time via Config/Secrets.xcconfig → Info.plist key `GoogleClientSecret`.
    static let googleClientSecret: String = {
        Bundle.main.infoDictionary?["GoogleClientSecret"] as? String ?? ""
    }()

    // MARK: - Microsoft

    /// Application (client) ID from Azure AD / Entra ID.
    static let microsoftClientID = ""

    /// Tenant ID. Use "common" for multi-tenant apps or supply a specific
    /// tenant GUID / domain for single-tenant apps.
    static let microsoftTenantID = "common"

    /// OAuth 2.0 client secret from Azure AD / Entra ID.
    /// Leave empty if the app is registered as a public client in Azure
    /// (enable "Allow public client flows" under Authentication in the portal).
    /// Microsoft will reject a non-empty secret for public-client registrations.
    static let microsoftClientSecret = ""

    // MARK: - Shared

    /// Custom URL scheme redirect URI used by Microsoft OAuth.
    /// Must be registered in the Azure portal and declared in Info.plist URL Types.
    static let redirectURI = "aspect://oauth/callback"

    /// Loopback redirect URI for Google OAuth. Google's Desktop app policy
    /// requires `http://127.0.0.1` (not `localhost`); any ephemeral port is
    /// accepted without prior registration.
    static func googleRedirectURI(port: UInt16) -> String {
        "http://127.0.0.1:\(port)"
    }

    // MARK: - Scopes

    static let googleScopes = ["https://www.googleapis.com/auth/calendar", "email"]
    static let microsoftScopes = ["Calendars.ReadWrite", "offline_access"]
}
