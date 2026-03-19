import Foundation
import SwiftData

// MARK: - MatchType

enum MatchType: String, Codable, CaseIterable {
    /// Exact match against an app's bundle identifier.
    case bundleID
    /// Regular-expression match against the frontmost window title.
    /// Optionally scoped to a specific bundle ID via `LabelRule.appBundleID`.
    case windowTitleRegex
}

// MARK: - LabelRule

@Model
final class LabelRule {

    // MARK: - Stored Properties

    @Attribute(.unique) var id: UUID
    var label: String
    var matchType: MatchType
    var matchValue: String
    /// When set and `matchType == .windowTitleRegex`, the rule only fires for this bundle ID.
    var appBundleID: String?
    /// Higher values are evaluated first.
    var priority: Int
    /// Optional hex color string (e.g. "#FF5733") used to tint this label in the UI.
    var colorHex: String?

    // MARK: - Init

    init(
        id: UUID = UUID(),
        label: String,
        matchType: MatchType,
        matchValue: String,
        appBundleID: String? = nil,
        priority: Int = 0,
        colorHex: String? = nil
    ) {
        self.id = id
        self.label = label
        self.matchType = matchType
        self.matchValue = matchValue
        self.appBundleID = appBundleID
        self.priority = priority
        self.colorHex = colorHex
    }

    // MARK: - Cached Regex

    /// Lazily compiled `Regex` derived from `matchValue`.
    ///
    /// `@Transient` tells SwiftData to ignore this property; the value is
    /// recomputed on first access after each load and then reused for the
    /// lifetime of the object.
    @Transient private var _cachedRegex: Regex<AnyRegexOutput>?

    /// Returns the compiled regex for `matchValue`, building it once and
    /// caching it for all subsequent calls on this instance.
    private var compiledRegex: Regex<AnyRegexOutput>? {
        if let cached = _cachedRegex { return cached }
        let built = try? Regex(matchValue)
        _cachedRegex = built
        return built
    }

    // MARK: - Matching

    /// Returns `true` when this rule applies to the given bundle ID and window title.
    func matches(bundleID: String, windowTitle: String) -> Bool {
        switch matchType {
        case .bundleID:
            return bundleID.localizedCaseInsensitiveContains(matchValue)

        case .windowTitleRegex:
            // If scoped to a specific app, bundle ID must match first.
            if let scopedBundle = appBundleID, scopedBundle != bundleID {
                return false
            }
            guard let regex = compiledRegex else { return false }
            return (try? windowTitle.firstMatch(of: regex)) != nil
        }
    }
}
