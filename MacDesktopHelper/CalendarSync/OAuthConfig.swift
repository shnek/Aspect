import Foundation
import os

// MARK: - OAuthConfiguration

/// Static OAuth client configuration.
///
/// Register your own OAuth applications and fill in the placeholder values:
///   - Google: https://console.cloud.google.com/
///   - Microsoft: https://portal.azure.com/ (Azure AD / Entra ID)
///
/// Google requires `http://127.0.0.1:<port>`; Microsoft requires `http://localhost:<port>`.
/// Google accepts any ephemeral port without prior registration for Desktop
/// app clients. Microsoft requires `http://localhost` to be added under the
/// "Mobile and desktop applications" platform in the Azure portal.
enum OAuthConfiguration {

    // MARK: - Logging

    private static let logger = Logger(subsystem: "com.aspect.app", category: "OAuthConfiguration")

    // MARK: - Google

    /// OAuth 2.0 Client ID from Google Cloud Console.
    /// Injected at build time via Config/Secrets.xcconfig → Info.plist key `GoogleClientID`.
    static let googleClientID: String = {
        let value = Bundle.main.infoDictionary?["GoogleClientID"] as? String ?? ""
        if value.isEmpty || value.hasPrefix("$(") {
            logger.warning("GoogleClientID is empty. Google OAuth will fail. Set it in Config/Secrets.xcconfig.")
            return ""
        }
        return value
    }()

    /// OAuth 2.0 Client Secret from Google Cloud Console.
    /// Injected at build time via Config/Secrets.xcconfig → Info.plist key `GoogleClientSecret`.
    static let googleClientSecret: String = {
        let value = Bundle.main.infoDictionary?["GoogleClientSecret"] as? String ?? ""
        if value.isEmpty || value.hasPrefix("$(") {
            logger.warning("GoogleClientSecret is empty. Google OAuth will fail. Set it in Config/Secrets.xcconfig.")
            return ""
        }
        return value
    }()

    // MARK: - Microsoft

    /// Application (client) ID from Azure AD / Entra ID.
    /// Injected at build time via Config/Secrets.xcconfig → Info.plist key `MicrosoftClientID`.
    static let microsoftClientID: String = {
        let value = Bundle.main.infoDictionary?["MicrosoftClientID"] as? String ?? ""
        if value.isEmpty || value.hasPrefix("$(") {
            logger.warning("MicrosoftClientID is empty. Microsoft OAuth will fail. Set it in Config/Secrets.xcconfig.")
            return ""
        }
        return value
    }()

    /// Tenant ID. Use "common" for multi-tenant apps or supply a specific
    /// tenant GUID / domain for single-tenant apps.
    /// Injected at build time via Config/Secrets.xcconfig → Info.plist key `MicrosoftTenantID`.
    static let microsoftTenantID: String = {
        let value = Bundle.main.infoDictionary?["MicrosoftTenantID"] as? String ?? ""
        if value.isEmpty || value.hasPrefix("$(") {
            logger.warning("MicrosoftTenantID is empty. Microsoft OAuth will fail. Set it in Config/Secrets.xcconfig.")
            return ""
        }
        return value
    }()

    /// OAuth 2.0 client secret from Azure AD / Entra ID.
    /// Leave empty if the app is registered as a public client in Azure
    /// (enable "Allow public client flows" under Authentication in the portal).
    /// Microsoft will reject a non-empty secret for public-client registrations.
    static let microsoftClientSecret = ""

    // MARK: - Shared

    /// Redirect URI for Google OAuth Desktop app flows.
    /// Google requires `http://127.0.0.1` (not `localhost`); any ephemeral
    /// port is accepted without prior registration.
    static func googleRedirectURI(port: UInt16) -> String {
        "http://127.0.0.1:\(port)"
    }

    /// Redirect URI for Microsoft Azure AD / Entra ID native app flows.
    /// Microsoft requires `http://localhost` (not `127.0.0.1`) for loopback
    /// redirect URIs. Register this URI under the "Mobile and desktop
    /// applications" platform in the Azure portal.
    static func microsoftRedirectURI(port: UInt16) -> String {
        "http://localhost:\(port)"
    }

    // MARK: - Scopes

    static let googleScopes = ["https://www.googleapis.com/auth/calendar", "email"]
    static let microsoftScopes = ["Calendars.ReadWrite", "offline_access"]
}
