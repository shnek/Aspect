import Foundation
import os

// MARK: - CalendarClientError

/// Errors raised by calendar API clients.
enum CalendarClientError: LocalizedError {
    case syncTokenExpired
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case httpError(statusCode: Int, body: String)
    case decodingError(underlying: Error)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .syncTokenExpired:
            return "The incremental sync token has expired. A full sync is required."
        case .unauthorized:
            return "The access token was rejected (HTTP 401). Re-authentication required."
        case .rateLimited(let after):
            if let after { return "Rate limited. Retry after \(Int(after)) seconds." }
            return "Rate limited by the server."
        case .httpError(let code, let body):
            return "HTTP \(code): \(body)"
        case .decodingError(let underlying):
            return "Failed to decode Google Calendar response: \(underlying.localizedDescription)"
        case .invalidURL:
            return "Could not construct a valid API URL."
        }
    }
}

// MARK: - GoogleCalendarClient

/// REST client for the Google Calendar API v3.
///
/// - Supports incremental sync via `nextSyncToken`.
/// - On HTTP 410 (Gone), clears the stored sync token and retries a full sync.
/// - On HTTP 401, throws `CalendarClientError.unauthorized` — the caller
///   should re-authenticate and retry.
/// - On HTTP 429, throws `CalendarClientError.rateLimited` with the
///   `Retry-After` value from the response header when present.
actor GoogleCalendarClient {

    // MARK: - Logging

    private let logger = Logger(subsystem: "com.aspect.app", category: "GoogleCalendarClient")

    // MARK: - Dependencies

    private let networkService: NetworkService
    private let oauthCoordinator: OAuthCoordinator
    private let oauthConfig: OAuthConfig

    // MARK: - Constants

    private let baseURL = "https://www.googleapis.com/calendar/v3"
    /// Days before today to include in a full (non-incremental) sync window.
    private let pastDays: Int = 30
    /// Days ahead of today to include in the sync window.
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

    /// Fetches events for the account's primary calendar.
    ///
    /// Uses incremental sync when `account.syncToken` is set. Automatically
    /// falls back to a full sync if the server returns HTTP 410 (token expired).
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
        do {
            return try await fetchEventsRequest(
                account: account,
                accessToken: token,
                syncToken: account.syncToken
            )
        } catch CalendarClientError.syncTokenExpired {
            // 410 Gone — sync token is stale. Fall back to full sync.
            return try await fetchEventsRequest(
                account: account,
                accessToken: token,
                syncToken: nil
            )
        }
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
        do {
            return try await fetchEventsRequest(
                calendarId: snapshot.calendarId,
                syncToken: snapshot.syncToken,
                accessToken: token,
                snapshot: snapshot
            )
        } catch CalendarClientError.syncTokenExpired {
            return try await fetchEventsRequest(
                calendarId: snapshot.calendarId,
                syncToken: nil,
                accessToken: token,
                snapshot: snapshot
            )
        }
    }

    /// Creates a new event on the account's selected calendar.
    ///
    /// - Returns: The provider-assigned event ID.
    func createEvent(account: AccountSnapshot, event: CalendarEvent) async throws -> String {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: account,
            config: oauthConfig
        )
        guard let url = URL(string: "\(baseURL)/calendars/\(percentEncoded(account.calendarId))/events") else {
            throw CalendarClientError.invalidURL
        }

        let body = try JSONSerialization.data(withJSONObject: googleEventPayload(from: event))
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
                    domain: "GoogleCalendarClient",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Missing 'id' in create response"]
                )
            )
        }
        return id
    }

    /// Replaces an existing event with the supplied values (HTTP PUT).
    func updateEvent(account: AccountSnapshot, eventID: String, event: CalendarEvent) async throws {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: account,
            config: oauthConfig
        )
        guard let url = URL(
            string: "\(baseURL)/calendars/\(percentEncoded(account.calendarId))/events/\(percentEncoded(eventID))"
        ) else {
            throw CalendarClientError.invalidURL
        }

        let body = try JSONSerialization.data(withJSONObject: googleEventPayload(from: event))
        let request = NetworkService.authenticatedRequest(
            url: url,
            accessToken: token,
            method: "PUT",
            body: body
        )

        _ = try await performRequest(request, refreshingTokenFor: account)
    }

    /// Deletes an event from the account's selected calendar.
    func deleteEvent(account: AccountSnapshot, eventID: String) async throws {
        let token = try await oauthCoordinator.validAccessToken(
            forSnapshot: account,
            config: oauthConfig
        )
        guard let url = URL(
            string: "\(baseURL)/calendars/\(percentEncoded(account.calendarId))/events/\(percentEncoded(eventID))"
        ) else {
            throw CalendarClientError.invalidURL
        }

        var request = NetworkService.authenticatedRequest(url: url, accessToken: token)
        request.httpMethod = "DELETE"

        // DELETE returns 204 No Content; performRequest handles empty bodies.
        _ = try await performRequest(request, refreshingTokenFor: account)
    }

    /// Fetches the list of calendars available on this Google account.
    func fetchCalendarList(accessToken: String) async throws -> [CalendarListEntry] {
        guard let url = URL(string: "\(baseURL)/users/me/calendarList") else {
            throw CalendarClientError.invalidURL
        }
        let request = NetworkService.authenticatedRequest(url: url, accessToken: accessToken)
        let data = try await performRequest(request, refreshingTokenFor: nil)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let items = json["items"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let summary = item["summary"] as? String ?? id
            let isPrimary = item["primary"] as? Bool ?? false
            return CalendarListEntry(id: id, summary: summary, isPrimary: isPrimary)
        }
    }

    // MARK: - Private: Core Request

    /// Executes `request` with retry logic for transient errors (429, 5xx),
    /// maps HTTP status codes to `CalendarClientError`, and returns the body.
    ///
    /// On HTTP 401, `snapshot` is used to refresh the access token and the
    /// request is rebuilt with the new token and retried once (Fix 8).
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
            let freshToken = try await oauthCoordinator.refreshGoogleToken(
                forAccount: snapshot.id,
                clientID: oauthConfig.googleClientID,
                clientSecret: oauthConfig.googleClientSecret
            )
            // Rebuild the request with the refreshed token.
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

    private func extractStatusCode(from error: NetworkError) -> Int {
        switch error {
        case .clientError(let code): return code
        case .serverError(let code): return code
        default: return -1
        }
    }

    // MARK: - Private: Fetch Implementation

    private func fetchEventsRequest(
        account: CalendarAccount,
        accessToken: String,
        syncToken: String?
    ) async throws -> CalendarFetchResult {
        let snapshot = AccountSnapshot(
            id: account.id,
            provider: account.provider,
            syncToken: account.syncToken,
            displayName: account.displayName,
            emailAddress: account.emailAddress,
            calendarId: account.calendarId
        )
        return try await fetchEventsRequest(
            calendarId: account.calendarId,
            syncToken: syncToken,
            accessToken: accessToken,
            snapshot: snapshot
        )
    }

    private func fetchEventsRequest(
        calendarId: String,
        syncToken: String?,
        accessToken: String,
        isIncremental: Bool? = nil,
        snapshot: AccountSnapshot? = nil
    ) async throws -> CalendarFetchResult {
        let incremental = isIncremental ?? (syncToken != nil)
        let firstURL = try buildListURL(calendarId: calendarId, syncToken: syncToken)
        return try await fetchAllPages(
            calendarId: calendarId,
            startURL: firstURL,
            accessToken: accessToken,
            isIncremental: incremental,
            snapshot: snapshot
        )
    }

    /// Follows `nextPageToken` pages until exhausted, accumulating all events.
    /// The `nextSyncToken` from the final page is returned as the new sync token.
    private func fetchAllPages(
        calendarId: String,
        startURL: URL,
        accessToken: String,
        isIncremental: Bool = false,
        snapshot: AccountSnapshot? = nil
    ) async throws -> CalendarFetchResult {
        var allEvents: [CalendarEvent] = []
        var currentURL: URL = startURL
        var finalSyncToken: String?

        while true {
            let request = NetworkService.authenticatedRequest(url: currentURL, accessToken: accessToken)
            let data = try await performRequest(request, refreshingTokenFor: snapshot)
            let page = try parseListResponse(data: data, calendarId: calendarId)

            allEvents.append(contentsOf: page.events)

            if let token = page.syncToken {
                // nextSyncToken is only present on the last page.
                finalSyncToken = token
                break
            }

            if let nextURL = page.nextPageURL {
                currentURL = nextURL
            } else {
                // No continuation — unexpected but handle gracefully.
                break
            }
        }

        return CalendarFetchResult(
            events: allEvents,
            syncToken: finalSyncToken,
            hasMore: false,
            nextPageURL: nil,
            isIncremental: isIncremental
        )
    }

    // MARK: - Private: URL Builder

    private func buildListURL(calendarId: String, syncToken: String?) throws -> URL {
        guard var components = URLComponents(
            string: "\(baseURL)/calendars/\(percentEncoded(calendarId))/events"
        ) else {
            throw CalendarClientError.invalidURL
        }

        if let syncToken {
            // Incremental sync: pass the token; ignore time bounds.
            components.queryItems = [
                URLQueryItem(name: "syncToken", value: syncToken),
                URLQueryItem(name: "singleEvents", value: "true"),
            ]
        } else {
            // Full sync: bound the window to ±30/+60 days.
            let now = Date()
            let timeMin = now.addingTimeInterval(-Double(pastDays) * 86_400)
            let timeMax = now.addingTimeInterval(Double(futureDays) * 86_400)
            components.queryItems = [
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "timeMin", value: iso8601(timeMin)),
                URLQueryItem(name: "timeMax", value: iso8601(timeMax)),
                URLQueryItem(name: "maxResults", value: "2500"),
            ]
        }

        guard let url = components.url else {
            throw CalendarClientError.invalidURL
        }
        return url
    }

    // MARK: - Private: Response Parsing

    private func parseListResponse(data: Data, calendarId: String) throws -> CalendarFetchResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CalendarClientError.decodingError(
                underlying: NSError(
                    domain: "GoogleCalendarClient",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Response is not valid JSON"]
                )
            )
        }

        let items = json["items"] as? [[String: Any]] ?? []
        let events = items.compactMap { parseGoogleEvent($0) }
        let nextSyncToken = json["nextSyncToken"] as? String
        let nextPageToken = json["nextPageToken"] as? String

        var nextPageURL: URL?
        if let token = nextPageToken, var components = URLComponents(
            string: "\(baseURL)/calendars/\(percentEncoded(calendarId))/events"
        ) {
            components.queryItems = [
                URLQueryItem(name: "pageToken", value: token),
                URLQueryItem(name: "singleEvents", value: "true"),
            ]
            nextPageURL = components.url
        }

        return CalendarFetchResult(
            events: events,
            syncToken: nextSyncToken,
            hasMore: nextPageToken != nil,
            nextPageURL: nextPageURL
        )
    }

    /// Maps a single Google Calendar JSON object to a `CalendarEvent`.
    ///
    /// Google uses RFC 3339 timestamps for timed events and bare date strings
    /// (`YYYY-MM-DD`) for all-day events stored under `start.date` instead of
    /// `start.dateTime`.
    private func parseGoogleEvent(_ item: [String: Any]) -> CalendarEvent? {
        guard let id = item["id"] as? String else { return nil }

        let summary = item["summary"] as? String ?? "(No Title)"
        let description = item["description"] as? String
        let location = item["location"] as? String

        // Timestamps
        let start = item["start"] as? [String: Any] ?? [:]
        let end   = item["end"]   as? [String: Any] ?? [:]

        let isAllDay = start["date"] != nil
        let startDate: Date
        let endDate: Date

        if isAllDay {
            guard let sd = parseBareDate(start["date"] as? String),
                  let ed = parseBareDate(end["date"]   as? String) else {
                logger.warning("Skipping Google event \(id): could not parse all-day date fields")
                return nil
            }
            startDate = sd
            endDate   = ed
        } else {
            guard let sd = parseRFC3339(start["dateTime"] as? String),
                  let ed = parseRFC3339(end["dateTime"]   as? String) else {
                logger.warning("Skipping Google event \(id): could not parse dateTime fields")
                return nil
            }
            startDate = sd
            endDate   = ed
        }

        let lastModified: Date
        if let parsed = parseRFC3339(item["updated"] as? String) {
            lastModified = parsed
        } else {
            logger.warning("Google event \(id): missing or unparseable 'updated' field, using current time")
            lastModified = Date()
        }

        // Status
        let rawStatus = item["status"] as? String ?? "confirmed"
        let status: EventStatus
        switch rawStatus {
        case "tentative":  status = .tentative
        case "cancelled":  status = .cancelled
        default:           status = .confirmed
        }

        // Organiser
        let organizerDict = item["organizer"] as? [String: Any]
        let organizer = (organizerDict?["displayName"] as? String)
            ?? (organizerDict?["email"] as? String)

        // Attendees
        let attendeeList = item["attendees"] as? [[String: Any]] ?? []
        let attendees = attendeeList.compactMap {
            ($0["email"] as? String) ?? ($0["displayName"] as? String)
        }

        // Extended properties for cascade detection.
        let privateProps = (item["extendedProperties"] as? [String: Any])?["private"] as? [String: Any]
        let originAccountID = privateProps?["originAccountID"] as? String
        let originEventID   = privateProps?["originEventID"] as? String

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

    /// Serialises a `CalendarEvent` into the JSON shape expected by the
    /// Google Calendar v3 API for create/update requests.
    private func googleEventPayload(from event: CalendarEvent) -> [String: Any] {
        var payload: [String: Any] = [
            "summary": event.summary,
        ]

        if let description = event.description {
            payload["description"] = description
        }
        if let location = event.location {
            payload["location"] = location
        }

        if event.isAllDay {
            payload["start"] = ["date": bareDate(from: event.startDate)]
            payload["end"]   = ["date": bareDate(from: event.endDate)]
        } else {
            payload["start"] = ["dateTime": iso8601(event.startDate), "timeZone": "UTC"]
            payload["end"]   = ["dateTime": iso8601(event.endDate),   "timeZone": "UTC"]
        }

        // Extended properties for cascade detection.
        if let accountID = event.originAccountID, let eventID = event.originEventID {
            payload["extendedProperties"] = [
                "private": [
                    "originAccountID": accountID,
                    "originEventID": eventID,
                ]
            ]
        }

        return payload
    }

    // MARK: - Private: Date Helpers

    private func iso8601(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private func parseRFC3339(_ string: String?) -> Date? {
        guard let string else { return nil }
        return ISO8601DateFormatter().date(from: string)
    }

    /// Parses a bare `YYYY-MM-DD` date string into a `Date` at midnight UTC.
    private func parseBareDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.date(from: string)
    }

    /// Formats a `Date` as a bare `YYYY-MM-DD` string in UTC for all-day events.
    private func bareDate(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    private func percentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
