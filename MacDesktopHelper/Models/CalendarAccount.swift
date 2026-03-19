import Foundation
import SwiftData

// MARK: - CalendarProvider

enum CalendarProvider: String, Codable, CaseIterable {
    case google
    case microsoft

    var displayName: String {
        switch self {
        case .google: "Google Calendar"
        case .microsoft: "Microsoft Outlook"
        }
    }
}

// MARK: - CalendarAccount

@Model
final class CalendarAccount {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    var displayName: String
    var emailAddress: String
    var provider: CalendarProvider
    var isPrimary: Bool
    var lastSyncDate: Date?
    /// Google incremental-sync token or Microsoft Graph delta link.
    /// NOTE: OAuth access/refresh tokens must be stored in the Keychain, not here.
    var syncToken: String?
    var isEnabled: Bool
    /// Provider-specific calendar identifier. Defaults to `"primary"` for
    /// Google (the user's main calendar) and `""` for Microsoft (default calendar).
    var calendarId: String = "primary"

    // MARK: - Init

    init(
        id: UUID = UUID(),
        displayName: String,
        emailAddress: String,
        provider: CalendarProvider,
        isPrimary: Bool = false,
        lastSyncDate: Date? = nil,
        syncToken: String? = nil,
        isEnabled: Bool = true,
        calendarId: String = "primary"
    ) {
        self.id = id
        self.displayName = displayName
        self.emailAddress = emailAddress
        self.provider = provider
        self.isPrimary = isPrimary
        self.lastSyncDate = lastSyncDate
        self.syncToken = syncToken
        self.isEnabled = isEnabled
        self.calendarId = calendarId
    }

    // MARK: - Computed Properties

    /// A provider-scoped unique key for this account.
    ///
    /// Combines `provider` and `emailAddress` so the same email address can be
    /// linked to both Google and Microsoft without conflicting. Use this when
    /// you need to enforce uniqueness at the insertion site.
    var compositeKey: String {
        "\(provider.rawValue):\(emailAddress)"
    }

    /// Keychain service name for OAuth tokens scoped to this account.
    /// Use this as the `service` parameter when reading/writing to the Keychain.
    var keychainServiceName: String {
        "com.aspect.app.oauth.\(provider.rawValue).\(id.uuidString)"
    }

    /// Whether an incremental sync is possible (a token/delta link has been stored).
    var supportsIncrementalSync: Bool { syncToken != nil }
}
