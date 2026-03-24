import Foundation
import SwiftData

@Model
final class SyncedEventRecord {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    /// The `CalendarAccount.id` that owns the original event.
    var originAccountID: UUID
    /// The provider-assigned event ID on the origin calendar.
    var originEventID: String
    /// The `CalendarAccount.id` that received the mirrored event.
    var targetAccountID: UUID
    /// The provider-assigned event ID on the target calendar.
    var targetEventID: String
    var lastModified: Date
    /// SHA-256 (or similar) hash of the key event fields used to detect changes
    /// without fetching full event bodies.
    var eventFingerprint: String
    /// Number of consecutive failed deletion attempts. Used to discard stale
    /// records that can never be deleted (e.g. event already removed on the provider).
    var deletionAttempts: Int
    /// Unique key preventing duplicate records for the same origin -> target pair.
    /// Format: "\(originAccountID):\(originEventID):\(targetAccountID)"
    @Attribute(.unique) var compositeKey: String

    // MARK: - Init

    init(
        id: UUID = UUID(),
        originAccountID: UUID,
        originEventID: String,
        targetAccountID: UUID,
        targetEventID: String,
        lastModified: Date = Date(),
        eventFingerprint: String,
        deletionAttempts: Int = 0
    ) {
        self.id = id
        self.originAccountID = originAccountID
        self.originEventID = originEventID
        self.targetAccountID = targetAccountID
        self.targetEventID = targetEventID
        self.lastModified = lastModified
        self.eventFingerprint = eventFingerprint
        self.deletionAttempts = deletionAttempts
        self.compositeKey = "\(originAccountID):\(originEventID):\(targetAccountID)"
    }

    // MARK: - Computed Properties

    /// Convenience tuple for bridging event ID pairs to provider API calls.
    var eventIDPair: (originEventID: String, targetEventID: String) {
        (originEventID, targetEventID)
    }
}
