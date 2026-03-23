import Foundation

// MARK: - OAuthConfiguration

/// Static OAuth client configuration.
///
/// Register your own OAuth applications and fill in the placeholder values:
///   - Google: https://console.cloud.google.com/
///   - Microsoft: https://portal.azure.com/ (Azure AD / Entra ID)
///
/// Both providers use a loopback redirect URI (`http://127.0.0.1:<port>`).
/// Google accepts any ephemeral port without prior registration for Desktop
/// app clients. Microsoft requires `http://127.0.0.1` to be added under the
/// "Mobile and desktop applications" platform in the Azure portal.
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
    static let microsoftClientID = "f552fa24-128f-48ce-8f65-d19fddb760c9"

    /// Tenant ID. Use "common" for multi-tenant apps or supply a specific
    /// tenant GUID / domain for single-tenant apps.
    static let microsoftTenantID = "952465bd-1acc-48d2-9059-8e3bd0b2dd96"

    /// OAuth 2.0 client secret from Azure AD / Entra ID.
    /// Leave empty if the app is registered as a public client in Azure
    /// (enable "Allow public client flows" under Authentication in the portal).
    /// Microsoft will reject a non-empty secret for public-client registrations.
    static let microsoftClientSecret = ""

    // MARK: - Shared

    /// Loopback redirect URI used by both Google and Microsoft OAuth flows.
    /// Google's Desktop app policy requires `http://127.0.0.1` (not `localhost`);
    /// any ephemeral port is accepted without prior Google registration.
    /// Microsoft requires this URI to be registered in the Azure portal under
    /// the "Mobile and desktop applications" platform.
    static func loopbackRedirectURI(port: UInt16) -> String {
        "http://127.0.0.1:\(port)"
    }

    // MARK: - Scopes

    static let googleScopes = ["https://www.googleapis.com/auth/calendar", "email"]
    static let microsoftScopes = ["Calendars.ReadWrite", "offline_access"]
}
