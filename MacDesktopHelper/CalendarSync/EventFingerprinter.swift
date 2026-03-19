import Foundation
import CryptoKit

// MARK: - EventFingerprinter

/// Produces a stable SHA-256 fingerprint of the event fields that matter for
/// change detection. Used by SyncEngine to decide whether a copy needs updating
/// without comparing every field individually.
struct EventFingerprinter {

    /// Unit separator (U+001F) used to delimit fields so that adjacent
    /// concatenations cannot produce accidental collisions.
    private static let delimiter = "\u{1F}"

    nonisolated(unsafe) private static let iso8601Formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Record separator (U+001E) used as a secondary delimiter between attendee entries
    /// so that adjacent attendee strings cannot produce accidental collisions.
    private static let attendeeDelimiter = "\u{1E}"

    /// Returns a 64-character lowercase hex SHA-256 digest of the key fields.
    ///
    /// Fields included: summary, description, location, startDate, endDate, attendees.
    /// Attendees are sorted alphabetically before hashing so that reordering alone
    /// does not trigger a spurious update. Including attendees ensures that attendee
    /// changes on the original event are propagated to full copies.
    static func fingerprint(_ event: CalendarEvent) -> String {
        let sortedAttendees = event.attendees.sorted().joined(separator: attendeeDelimiter)
        let components: [String] = [
            event.summary,
            event.description ?? "",
            event.location ?? "",
            iso8601Formatter.string(from: event.startDate),
            iso8601Formatter.string(from: event.endDate),
            sortedAttendees,
        ]
        let raw = components.joined(separator: delimiter)
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
