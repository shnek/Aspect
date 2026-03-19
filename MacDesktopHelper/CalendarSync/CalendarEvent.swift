import Foundation

// MARK: - EventStatus

/// Normalised event status across Google and Microsoft providers.
enum EventStatus: String, Sendable, Codable {
    case confirmed
    case tentative
    case cancelled
}

// MARK: - CalendarEvent

/// Provider-agnostic in-memory event model. Not persisted via SwiftData;
/// use `SyncedEventRecord` for persistence.
struct CalendarEvent: Sendable, Codable {

    // MARK: - Properties

    /// Provider-assigned event identifier.
    let id: String
    /// Human-readable title.
    let summary: String
    let description: String?
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
    let lastModified: Date
    let status: EventStatus
    /// Organiser display name or email address.
    let organizer: String?
    /// Attendee email addresses.
    let attendees: [String]

    // MARK: - Cascade-prevention fields

    /// The `CalendarAccount.id` that originally produced this event.
    /// Populated when constructing a copy-event payload so the target
    /// provider can store it as an extended property and the sync engine
    /// can detect its own writes.
    var originAccountID: String?
    /// The event ID on the origin calendar. Paired with `originAccountID`.
    var originEventID: String?
}

// MARK: - CalendarFetchResult

/// Returned by both `GoogleCalendarClient` and `MicrosoftGraphClient`.
struct CalendarFetchResult: Sendable {
    /// Events returned in this page.
    let events: [CalendarEvent]
    /// Google `nextSyncToken` or Microsoft `@odata.deltaLink`. `nil` when
    /// the provider did not include one (e.g. mid-page in a paged response).
    let syncToken: String?
    /// `true` when a `nextPageToken` / `@odata.nextLink` was present,
    /// indicating the caller should page further before considering the
    /// sync complete.
    let hasMore: Bool
    /// The next-page URL for use in a follow-up request; only set when
    /// `hasMore` is `true`.
    let nextPageURL: URL?

    // MARK: - Init

    /// Whether this result came from an incremental (syncToken / deltaLink)
    /// fetch. Incremental results only contain changed events, so they must
    /// NOT be used for deletion detection.
    let isIncremental: Bool

    init(
        events: [CalendarEvent],
        syncToken: String? = nil,
        hasMore: Bool = false,
        nextPageURL: URL? = nil,
        isIncremental: Bool = false
    ) {
        self.events = events
        self.syncToken = syncToken
        self.hasMore = hasMore
        self.nextPageURL = nextPageURL
        self.isIncremental = isIncremental
    }
}

// MARK: - CalendarListEntry

/// A calendar available on a provider account, returned by fetchCalendarList.
struct CalendarListEntry: Sendable, Identifiable {
    let id: String
    let summary: String
    let isPrimary: Bool
}
