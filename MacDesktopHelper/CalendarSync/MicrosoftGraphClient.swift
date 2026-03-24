import Foundation
import os

// MARK: - MicrosoftGraphClient

/// REST client for the Microsoft Graph API v1.0 Calendar endpoints.
///
/// - Supports delta sync via `@odata.deltaLink` stored in `account.syncToken`.
/// - Handles `@odata.nextLink` pagination transparently within a single call.
/// - On HTTP 401 the caller receives `CalendarClientError.unauthorized`.
/// - On HTTP 429 the caller receives `CalendarClientError.rateLimited` with
///   the parsed `Retry-After` value.
///
/// Microsoft does not use a 410 code for delta sync expiry — instead it
/// returns a 410 on the delta URL itself, which is handled the same way as
/// Google's syncToken expiry.
actor MicrosoftGraphClient {

    // MARK: - Logging

    private let logger = Logger(subsystem: "com.aspect.app", category: "MicrosoftGraphClient")

    // MARK: - Dependencies

    private let networkService: NetworkService
    private let oauthCoordinator: OAuthCoordinator
    private let oauthConfig: OAuthConfig

    // MARK: - Constants

    private let baseURL = "https://graph.microsoft.com/v1.0"
    private let pastDays: Int = 30
    private let futureDays: Int = 60

    // MARK: - Init

    init(
        networkService: NetworkService = .shared,
        oauthCoordinator: OAuthCoordinator,
        oauthConfig: OAuthConfig = .fromStatic
    ) {
        self.networkService = networkService
        self.oauthCoordinator = oauthCoordinator
        self.oauthConfig = oauthConfig
    }

    // MARK: - Public API

    /// Fetches events from the default calendar using delta sync when possible.
    ///
    /// - If `account.syncToken` is a delta link, it is used directly and the
    ///   response may contain deleted/modified events.
    /// - If the delta link is stale (410), the client falls back to a full
    ///   `calendarView` fetch.
    /// - All pages are consumed; the final `@odata.deltaLink` is returned in
    ///   `CalendarFetchResult.syncToken`.
    func fetchEvents(account: CalendarAccount) async throws -> CalendarFetchResult {
        let snapshot = AccountSnapshot(
            id: account.id,
            provider: account.provider,
            syncToken: account.syncToken,
            displayName: account.displayName,
            emailAddress: account.emailAddress,
            calendarId: account.calendarId
        )
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: snapshot,
            config: oauthConfig
        )

        if let deltaLink = account.syncToken, let deltaURL = URL(string: deltaLink) {
            do {
                return try await fetchAllPages(
                    startURL: deltaURL,
                    accessToken: token,
                    isIncremental: true,
                    snapshot: snapshot
                )
            } catch CalendarClientError.syncTokenExpired {
                // Delta link expired — fall through to a full sync.
            }
        }

        // Full sync via calendarView/delta.
        let initialURL = try buildDeltaURL()
        return try await fetchAllPages(
            startURL: initialURL,
            accessToken: token,
            isIncremental: false,
            snapshot: snapshot
        )
    }

    /// Snapshot-based overload used by `SyncEngine`'s parallel fetch tasks.
    ///
    /// Accepts an `AccountSnapshot` instead of a `CalendarAccount` so that
    /// the call can be made from a child task without crossing actor boundaries.
    func fetchEvents(snapshot: AccountSnapshot) async throws -> CalendarFetchResult {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: snapshot,
            config: oauthConfig
        )

        if let deltaLink = snapshot.syncToken, let deltaURL = URL(string: deltaLink) {
            do {
                return try await fetchAllPages(
                    startURL: deltaURL,
                    accessToken: token,
                    isIncremental: true,
                    snapshot: snapshot
                )
            } catch CalendarClientError.syncTokenExpired {
                // Delta link expired — fall through to a full sync.
            }
        }

        let initialURL = try buildDeltaURL()
        return try await fetchAllPages(
            startURL: initialURL,
            accessToken: token,
            isIncremental: false,
            snapshot: snapshot
        )
    }

    /// Creates a new event on the user's default calendar.
    ///
    /// - Returns: The Graph-assigned event ID.
    func createEvent(account: AccountSnapshot, event: CalendarEvent) async throws -> String {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: account,
            config: oauthConfig
        )
        guard let url = URL(string: "\(baseURL)/me/events") else {
            throw CalendarClientError.invalidURL
        }

        let body = try JSONSerialization.data(
            withJSONObject: microsoftEventPayload(from: event)
        )
        let request = NetworkService.authenticatedRequest(
            url: url,
            accessToken: token,
            method: "POST",
            body: body
        )

        let data = try await performRequest(request, refreshingTokenFor: account)
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let id = json["id"] as? String
        else {
            throw CalendarClientError.decodingError(
                underlying: NSError(
                    domain: "MicrosoftGraphClient",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Missing 'id' in create response"]
                )
            )
        }
        return id
    }

    /// Updates an existing event with a PATCH request (partial update).
    func updateEvent(account: AccountSnapshot, eventID: String, event: CalendarEvent) async throws {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: account,
            config: oauthConfig
        )
        guard let url = URL(
            string: "\(baseURL)/me/events/\(percentEncoded(eventID))"
        ) else {
            throw CalendarClientError.invalidURL
        }

        let body = try JSONSerialization.data(
            withJSONObject: microsoftEventPayload(from: event)
        )
        let request = NetworkService.authenticatedRequest(
            url: url,
            accessToken: token,
            method: "PATCH",
            body: body
        )

        _ = try await performRequest(request, refreshingTokenFor: account)
    }

    /// Deletes an event from the user's default calendar.
    func deleteEvent(account: AccountSnapshot, eventID: String) async throws {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: account,
            config: oauthConfig
        )
        guard let url = URL(
            string: "\(baseURL)/me/events/\(percentEncoded(eventID))"
        ) else {
            throw CalendarClientError.invalidURL
        }

        var request = NetworkService.authenticatedRequest(url: url, accessToken: token)
        request.httpMethod = "DELETE"

        _ = try await performRequest(request, refreshingTokenFor: account)
    }

    // MARK: - Private: Pagination

    /// Follows `@odata.nextLink` pages until exhausted, then captures
    /// the final `@odata.deltaLink` as the new sync token.
    private func fetchAllPages(
        startURL: URL,
        accessToken: String,
        isIncremental: Bool = false,
        snapshot: AccountSnapshot? = nil
    ) async throws -> CalendarFetchResult {
        var allEvents: [CalendarEvent] = []
        var currentURL: URL = startURL
        var finalDeltaLink: String?

        while true {
            let request = NetworkService.authenticatedRequest(
                url: currentURL,
                accessToken: accessToken
            )
            let data = try await performRequest(request, refreshingTokenFor: snapshot)

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CalendarClientError.decodingError(
                    underlying: NSError(
                        domain: "MicrosoftGraphClient",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Response is not valid JSON"]
                    )
                )
            }

            let items = json["value"] as? [[String: Any]] ?? []
            let pageEvents = items.compactMap { parseMicrosoftEvent($0) }
            allEvents.append(contentsOf: pageEvents)

            if let deltaLink = json["@odata.deltaLink"] as? String {
                finalDeltaLink = deltaLink
                // Delta link signals the last page.
                break
            }

            if let nextLink = json["@odata.nextLink"] as? String,
               let nextURL = URL(string: nextLink) {
                currentURL = nextURL
            } else {
                // No continuation — unexpected for delta but handle gracefully.
                break
            }
        }

        return CalendarFetchResult(
            events: allEvents,
            syncToken: finalDeltaLink,
            hasMore: false,
            nextPageURL: nil,
            isIncremental: isIncremental
        )
    }

    // MARK: - Private: Core Request

    private func performRequest(
        _ request: URLRequest,
        refreshingTokenFor snapshot: AccountSnapshot? = nil
    ) async throws -> Data {
        do {
            let (data, _) = try await networkService.requestWithRetry(request)
            return data
        } catch NetworkError.unauthorized {
            // Fix 8: attempt a transparent token refresh and retry once.
            guard let snapshot else {
                throw CalendarClientError.unauthorized
            }
            let freshToken = try await oauthCoordinator.refreshMicrosoftToken(
                forAccount: snapshot.id,
                clientID: oauthConfig.microsoftClientID,
                tenantID: oauthConfig.microsoftTenantID,
                clientSecret: oauthConfig.microsoftClientSecret
            )
            var retryRequest = request
            retryRequest.setValue("Bearer \(freshToken)", forHTTPHeaderField: "Authorization")
            do {
                let (data, _) = try await networkService.requestWithRetry(retryRequest)
                return data
            } catch NetworkError.unauthorized {
                throw CalendarClientError.unauthorized
            } catch NetworkError.rateLimited(let retryAfter) {
                throw CalendarClientError.rateLimited(retryAfter: retryAfter)
            } catch NetworkError.clientError(let code) where code == 410 {
                throw CalendarClientError.syncTokenExpired
            } catch let networkErr as NetworkError {
                throw CalendarClientError.httpError(
                    statusCode: extractStatusCode(from: networkErr),
                    body: networkErr.localizedDescription
                )
            }
        } catch NetworkError.rateLimited(let retryAfter) {
            throw CalendarClientError.rateLimited(retryAfter: retryAfter)
        } catch NetworkError.clientError(let code) where code == 410 {
            throw CalendarClientError.syncTokenExpired
        } catch let networkErr as NetworkError {
            throw CalendarClientError.httpError(
                statusCode: extractStatusCode(from: networkErr),
                body: networkErr.localizedDescription
            )
        }
    }

    // MARK: - Private: URL Builder

    /// Builds the initial delta query URL with the configured time window.
    private func buildDeltaURL() throws -> URL {
        guard var components = URLComponents(
            string: "\(baseURL)/me/calendarView/delta"
        ) else {
            throw CalendarClientError.invalidURL
        }

        let now = Date()
        let timeMin = now.addingTimeInterval(-Double(pastDays) * 86_400)
        let timeMax = now.addingTimeInterval(Double(futureDays) * 86_400)

        components.queryItems = [
            URLQueryItem(name: "startDateTime", value: iso8601(timeMin)),
            URLQueryItem(name: "endDateTime",   value: iso8601(timeMax)),
        ]

        guard let url = components.url else {
            throw CalendarClientError.invalidURL
        }
        return url
    }

    // MARK: - Private: Response Parsing

    /// Maps a Microsoft Graph event JSON object to a `CalendarEvent`.
    ///
    /// Key differences from Google:
    /// - All-day flag is `isAllDay` (bool) on the event itself.
    /// - `start`/`end` always use `dateTime` and `timeZone` sub-keys for
    ///   timed events; for all-day events `dateTime` contains midnight local.
    /// - Status maps from `responseStatus.response` on the user's own entry,
    ///   with the event-level `isCancelled` flag used for cancelled status.
    /// - Attendees are under `attendees[].emailAddress.address`.
    private func parseMicrosoftEvent(_ item: [String: Any]) -> CalendarEvent? {
        guard let id = item["id"] as? String else { return nil }

        let summary     = item["subject"] as? String ?? "(No Title)"
        let bodyDict    = item["body"] as? [String: Any]
        let description = bodyDict?["content"] as? String
        let location    = (item["location"] as? [String: Any])?["displayName"] as? String
        let isAllDay    = item["isAllDay"] as? Bool ?? false

        let start = item["start"] as? [String: Any] ?? [:]
        let end   = item["end"]   as? [String: Any] ?? [:]

        let startDate: Date
        let endDate: Date

        // Graph uses the same dateTime/timeZone structure for both timed and all-day events.
        guard let sd = parseMicrosoftDateTime(start),
              let ed = parseMicrosoftDateTime(end) else {
            logger.warning("Skipping Microsoft event \(id): could not parse dateTime fields")
            return nil
        }
        startDate = sd
        endDate   = ed

        let lastModified: Date
        if let parsed = parseRFC3339(item["lastModifiedDateTime"] as? String) {
            lastModified = parsed
        } else {
            logger.warning("Microsoft event \(id): missing or unparseable 'lastModifiedDateTime', using current time")
            lastModified = Date()
        }

        // Status
        let isCancelled = item["isCancelled"] as? Bool ?? false
        let responseStatus = (item["responseStatus"] as? [String: Any])?["response"] as? String
        let status: EventStatus
        if isCancelled {
            status = .cancelled
        } else if responseStatus == "tentativelyAccepted" || responseStatus == "notResponded" {
            status = .tentative
        } else {
            status = .confirmed
        }

        // Organiser
        let organizerDict = (item["organizer"] as? [String: Any])?["emailAddress"] as? [String: Any]
        let organizer = (organizerDict?["name"] as? String)
            ?? (organizerDict?["address"] as? String)

        // Attendees
        let attendeeList = item["attendees"] as? [[String: Any]] ?? []
        let attendees: [String] = attendeeList.compactMap { attendee in
            let emailDict = attendee["emailAddress"] as? [String: Any]
            return (emailDict?["address"] as? String) ?? (emailDict?["name"] as? String)
        }

        // Extended properties for cascade detection (stored as singleValueLegacyExtendedProperties).
        let extProps = item["singleValueLegacyExtendedProperties"] as? [[String: Any]] ?? []
        var originAccountID: String?
        var originEventID: String?
        for prop in extProps {
            let propID = prop["id"] as? String ?? ""
            if propID.contains("originAccountID") {
                originAccountID = prop["value"] as? String
            } else if propID.contains("originEventID") {
                originEventID = prop["value"] as? String
            }
        }

        return CalendarEvent(
            id: id,
            summary: summary,
            description: description,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay,
            location: location,
            lastModified: lastModified,
            status: status,
            organizer: organizer,
            attendees: attendees,
            originAccountID: originAccountID,
            originEventID: originEventID
        )
    }

    // MARK: - Private: Event Payload

    /// Builds the JSON body for create/update requests in the Microsoft Graph
    /// event resource format.
    private func microsoftEventPayload(from event: CalendarEvent) -> [String: Any] {
        var payload: [String: Any] = [
            "subject": event.summary,
            "isAllDay": event.isAllDay,
        ]

        if let description = event.description {
            payload["body"] = ["contentType": "text", "content": description]
        }

        if let location = event.location {
            payload["location"] = ["displayName": location]
        }

        if event.isAllDay {
            // Graph requires the date-only format for all-day events, not dateTime.
            payload["start"] = [
                "date": bareDate(from: event.startDate),
                "timeZone": "UTC",
            ]
            payload["end"] = [
                "date": bareDate(from: event.endDate),
                "timeZone": "UTC",
            ]
        } else {
            payload["start"] = [
                "dateTime": iso8601(event.startDate),
                "timeZone": "UTC",
            ]
            payload["end"] = [
                "dateTime": iso8601(event.endDate),
                "timeZone": "UTC",
            ]
        }

        // Extended properties for cascade detection.
        if let accountID = event.originAccountID, let eventID = event.originEventID {
            payload["singleValueLegacyExtendedProperties"] = [
                [
                    "id": "String {00020329-0000-0000-C000-000000000046} Name originAccountID",
                    "value": accountID,
                ],
                [
                    "id": "String {00020329-0000-0000-C000-000000000046} Name originEventID",
                    "value": eventID,
                ],
            ]
        }

        return payload
    }

    // MARK: - Private: Date Helpers

    private func iso8601(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// Formats a `Date` as a bare `YYYY-MM-DD` string in UTC for all-day events.
    private func bareDate(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    /// Graph all-day events expect midnight in UTC without sub-second precision.
    private func iso8601MidnightUTC(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'00:00:00"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    private func parseRFC3339(_ string: String?) -> Date? {
        guard let string else { return nil }
        return ISO8601DateFormatter().date(from: string)
    }

    /// Parses a Microsoft Graph `{"dateTime": "...", "timeZone": "..."}` dict.
    ///
    /// The `dateTime` field uses ISO 8601 without a `Z` suffix when a named
    /// `timeZone` is also supplied. We attempt ISO 8601 first (works when the
    /// server omits `Z`), then fall back to a lenient DateFormatter.
    private func parseMicrosoftDateTime(_ dict: [String: Any]) -> Date? {
        guard let dateTimeString = dict["dateTime"] as? String else { return nil }

        // Try strict ISO 8601 first.
        if let date = ISO8601DateFormatter().date(from: dateTimeString) {
            return date
        }

        // Graph sometimes omits the trailing 'Z' — treat as UTC.
        let withZ = dateTimeString.hasSuffix("Z") ? dateTimeString : dateTimeString + "Z"
        if let date = ISO8601DateFormatter().date(from: withZ) {
            return date
        }

        // Last resort: lenient formatter.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSS"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.date(from: dateTimeString)
    }

    // MARK: - Private: Utilities

    private func percentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private func extractStatusCode(from error: NetworkError) -> Int {
        switch error {
        case .clientError(let code): return code
        case .serverError(let code): return code
        default: return -1
        }
    }
}
