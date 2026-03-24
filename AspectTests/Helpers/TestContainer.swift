import Foundation
import SwiftData
@testable import Aspect

// MARK: - TestContainer

enum TestContainer {
    /// Creates a throwaway in-memory ModelContainer for unit tests.
    ///
    /// Each call produces an isolated store — no data leaks between tests.
    static func make() throws -> ModelContainer {
        let schema = Schema([
            ActivitySession.self,
            LabelRule.self,
            DailySummary.self,
            SyncRule.self,
            CalendarAccount.self,
            SyncedEventRecord.self,
            SyncAuditEntry.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }
}
