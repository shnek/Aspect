import Foundation
import SwiftData

// MARK: - CopyType

enum CopyType: String, Codable, CaseIterable {
    /// Mirror the full event details (title, description, attendees, location, etc.).
    case full
    /// Copy only a "Busy" block — no details are exposed on the target calendar.
    case busy
    /// Do not copy anything; the rule exists to explicitly suppress syncing.
    case none

    var displayName: String {
        switch self {
        case .full: "Full details"
        case .busy: "Busy only"
        case .none: "Do not sync"
        }
    }
}

// MARK: - SyncRule

@Model
final class SyncRule {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    /// `CalendarAccount.id` of the calendar to copy events from.
    var sourceAccountID: UUID
    /// `CalendarAccount.id` of the calendar to copy events to.
    var targetAccountID: UUID
    var copyType: CopyType
    /// When `true`, the synced event body includes a "Source: <calendar name>" annotation.
    var includeSource: Bool
    var isEnabled: Bool

    // MARK: - Init

    init(
        id: UUID = UUID(),
        sourceAccountID: UUID,
        targetAccountID: UUID,
        copyType: CopyType,
        includeSource: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.sourceAccountID = sourceAccountID
        self.targetAccountID = targetAccountID
        self.copyType = copyType
        self.includeSource = includeSource
        self.isEnabled = isEnabled
    }

    // MARK: - Computed Properties

    /// Whether this rule will produce any events on the target calendar.
    var isEffective: Bool { isEnabled && copyType != .none }
}
