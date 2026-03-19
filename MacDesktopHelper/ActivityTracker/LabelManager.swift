import Foundation
import SwiftData
import os.log

// MARK: - LabelManager

/// Resolves a human-readable label for an activity session by evaluating
/// ``LabelRule`` records stored in SwiftData, in descending priority order.
///
/// Rules are fetched lazily and cached until the cache is explicitly invalidated
/// via ``invalidateCache()``. Call ``invalidateCache()`` any time the caller
/// knows rules have been inserted, updated, or deleted.
@MainActor
final class LabelManager {

    // MARK: - Dependencies

    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.aspect.app", category: "LabelManager")

    // MARK: - Cache

    /// Cached rules sorted by priority descending. `nil` means the cache is
    /// cold and must be populated on the next call to ``resolveLabel(bundleID:windowTitle:)``.
    private var cachedRules: [LabelRule]?

    // MARK: - Init

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Public API

    /// Returns the label of the first ``LabelRule`` that matches `bundleID` and
    /// `windowTitle`, evaluated in descending priority order. Falls back to
    /// `"Other"` when no rule matches.
    func resolveLabel(bundleID: String, windowTitle: String) -> String {
        let rules = fetchRules()
        for rule in rules {
            if rule.matches(bundleID: bundleID, windowTitle: windowTitle) {
                return rule.label
            }
        }
        return "Other"
    }

    /// Clears the in-memory rule cache so that the next ``resolveLabel`` call
    /// re-fetches from SwiftData. Call this after any CRUD operation on ``LabelRule``.
    func invalidateCache() {
        cachedRules = nil
    }

    // MARK: - Private Helpers

    /// Returns cached rules, fetching from SwiftData if the cache is cold.
    private func fetchRules() -> [LabelRule] {
        if let cached = cachedRules {
            return cached
        }

        let descriptor = FetchDescriptor<LabelRule>(
            sortBy: [SortDescriptor(\.priority, order: .reverse)]
        )

        do {
            let rules = try modelContext.fetch(descriptor)
            // Within the same priority, evaluate window-title rules before bundle-ID rules
            // (window-title rules are more specific).
            let sorted = rules.sorted { a, b in
                if a.priority != b.priority {
                    return a.priority > b.priority
                }
                // windowTitleRegex before bundleID at same priority
                return a.matchType == .windowTitleRegex && b.matchType == .bundleID
            }
            cachedRules = sorted
            return sorted
        } catch {
            logger.error("Failed to fetch LabelRules: \(error, privacy: .public)")
            return []
        }
    }
}
