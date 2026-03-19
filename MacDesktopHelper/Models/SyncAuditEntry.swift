import Foundation
import SwiftData

// MARK: - SyncAuditAction

/// The category of operation recorded by a `SyncAuditEntry`.
enum SyncAuditAction: String, Codable {
    case create
    case update
    case delete
    case error
}

// MARK: - SyncAuditEntry

/// Immutable record of a single sync operation. Used to show the user
/// what changed during each sync cycle and to diagnose problems.
///
/// Entries older than 30 days are pruned automatically during each sync
/// via `SyncEngine.pruneAuditLog()`.
@Model
final class SyncAuditEntry {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    var timestamp: Date
    /// Raw value of `SyncAuditAction`. Stored as `String` for SwiftData compatibility
    /// with enum types that are not directly supported by the persistence layer.
    var action: String
    var sourceAccount: String
    var targetAccount: String
    var eventSummary: String
    var details: String?

    // MARK: - Init

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        action: SyncAuditAction,
        sourceAccount: String,
        targetAccount: String,
        eventSummary: String,
        details: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.action = action.rawValue
        self.sourceAccount = sourceAccount
        self.targetAccount = targetAccount
        self.eventSummary = eventSummary
        self.details = details
    }

    // MARK: - Computed

    /// Typed representation of the stored `action` raw value.
    var auditAction: SyncAuditAction {
        SyncAuditAction(rawValue: action) ?? .error
    }
}
