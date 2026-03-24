import Foundation
import SwiftData
import os

// MARK: - SyncError

/// Describes a non-fatal error that occurred during a single sync cycle.
/// Non-fatal means the sync continues for other events/accounts even if one
/// operation fails.
enum SyncError: Error, Sendable {
    case fetchFailed(accountID: UUID, underlying: Error)
    case createFailed(originEventID: String, targetAccountID: UUID, underlying: Error)
    case updateFailed(originEventID: String, targetAccountID: UUID, underlying: Error)
    case deleteFailed(targetEventID: String, targetAccountID: UUID, underlying: Error)
}

extension SyncError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .fetchFailed(let id, let err):
            return "Fetch failed for account \(id): \(err.localizedDescription)"
        case .createFailed(let eid, let aid, let err):
            return "Create failed for event \(eid) on \(aid): \(err.localizedDescription)"
        case .updateFailed(let eid, let aid, let err):
            return "Update failed for event \(eid) on \(aid): \(err.localizedDescription)"
        case .deleteFailed(let tid, let aid, let err):
            return "Delete failed for target event \(tid) on \(aid): \(err.localizedDescription)"
        }
    }
}

// MARK: - SyncResult

/// Aggregated outcome of a single sync cycle.
struct SyncResult: Sendable {
    /// Stable identity so ForEach can distinguish results from the same second.
    let id: UUID
    let eventsCreated: Int
    let eventsUpdated: Int
    let eventsDeleted: Int
    let errors: [SyncError]
    let timestamp: Date

    init(
        id: UUID = UUID(),
        eventsCreated: Int,
        eventsUpdated: Int,
        eventsDeleted: Int,
        errors: [SyncError],
        timestamp: Date
    ) {
        self.id = id
        self.eventsCreated = eventsCreated
        self.eventsUpdated = eventsUpdated
        self.eventsDeleted = eventsDeleted
        self.errors = errors
        self.timestamp = timestamp
    }
}

// MARK: - AccountSnapshot

/// Plain-value snapshot of the fields needed by the parallel fetch tasks.
///
/// `CalendarAccount` is a `@Model` class and cannot cross actor boundaries.
/// We extract the required fields before entering the `withTaskGroup` call
/// and use this `Sendable` struct inside each child task instead.
struct AccountSnapshot: Sendable {
    let id: UUID
    let provider: CalendarProvider
    let syncToken: String?
    let displayName: String
    let emailAddress: String
    let calendarId: String
}

// MARK: - SyncEngine

/// Core synchronisation actor. Guarantees single-sync-at-a-time through actor
/// isolation — concurrent callers will queue behind the running `performSync`.
///
/// Conforms to `ModelActor` manually (rather than using `@ModelActor`) so that
/// the custom stored properties `googleClient` and `microsoftClient` can be
/// initialised alongside the required `modelExecutor` and `modelContainer`.
/// The `@ModelActor` macro generates its own `init(modelContainer:)` which has
/// no knowledge of additional stored properties, causing a Swift 6 compile error.
actor SyncEngine: ModelActor {

    // MARK: - ModelActor

    let modelExecutor: any ModelExecutor
    let modelContainer: ModelContainer

    // MARK: - Logging

    private let logger = Logger(subsystem: "com.aspect.app", category: "SyncEngine")

    // MARK: - Dependencies

    private let googleClient: GoogleCalendarClient
    private let microsoftClient: MicrosoftGraphClient

    // MARK: - Init

    init(
        googleClient: GoogleCalendarClient,
        microsoftClient: MicrosoftGraphClient,
        modelContainer: ModelContainer
    ) {
        self.googleClient = googleClient
        self.microsoftClient = microsoftClient
        let context = ModelContext(modelContainer)
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: context)
        self.modelContainer = modelContainer
    }

    // MARK: - Public API

    /// Executes a full sync cycle and returns a summary.
    ///
    /// The algorithm:
    /// 1. Load enabled accounts and all SyncedEventRecords from SwiftData.
    /// 2. Fetch current events from all accounts in parallel.
    /// 3. For each fetched event, apply the anti-cascade checks before
    ///    evaluating propagation rules.
    /// 4. Create, update, or delete copies on target calendars as needed.
    /// 5. Persist all SwiftData changes atomically at the end.
    func performSync() async throws -> SyncResult {
        // ------------------------------------------------------------------
        // 1. Load SwiftData state
        // ------------------------------------------------------------------

        let accounts = try modelContext.fetch(
            FetchDescriptor<CalendarAccount>(
                predicate: #Predicate { $0.isEnabled }
            )
        )

        let allRecords = try modelContext.fetch(FetchDescriptor<SyncedEventRecord>())

        // We need all SyncRules (enabled), then filter isEffective in-memory
        // because #Predicate cannot compare CopyType enum values reliably.
        let allEnabledRules = try modelContext.fetch(
            FetchDescriptor<SyncRule>(
                predicate: #Predicate { $0.isEnabled }
            )
        )
        let effectiveRules = allEnabledRules.filter(\.isEffective)
        logger.info("Starting sync cycle — \(accounts.count) account(s), \(effectiveRules.count) rule(s)")

        // ------------------------------------------------------------------
        // 2. Build in-memory lookup indexes
        // ------------------------------------------------------------------

        // targetEventID -> record  — used for anti-cascade check 1
        var targetEventIDToRecord: [String: SyncedEventRecord] = [:]
        // compositeKey -> record   — used for update detection
        var compositeKeyToRecord: [String: SyncedEventRecord] = [:]
        for record in allRecords {
            targetEventIDToRecord[record.targetEventID] = record
            compositeKeyToRecord[record.compositeKey] = record
        }

        // sourceAccountID -> [SyncRule]
        var rulesBySource: [UUID: [SyncRule]] = [:]
        for rule in effectiveRules {
            rulesBySource[rule.sourceAccountID, default: []].append(rule)
        }

        // accountID -> CalendarAccount
        var accountsByID: [UUID: CalendarAccount] = [:]
        for account in accounts {
            accountsByID[account.id] = account
        }

        // ------------------------------------------------------------------
        // 3. Fetch events from all accounts in parallel
        // ------------------------------------------------------------------

        // Snapshot CalendarAccount values before entering the task group.
        // PersistentModel instances cannot cross actor boundaries, so we pass
        // plain Sendable structs to the child tasks instead.
        // Always use syncToken: nil so we get a full event list.
        // Incremental sync only returns changed events, which breaks
        // propagation of unchanged events and deletion detection.
        let snapshots = accounts.map {
            AccountSnapshot(
                id: $0.id,
                provider: $0.provider,
                syncToken: nil,
                displayName: $0.displayName,
                emailAddress: $0.emailAddress,
                calendarId: $0.calendarId
            )
        }

        typealias FetchOutcome = (snapshot: AccountSnapshot, result: CalendarFetchResult)
        var fetchOutcomes: [FetchOutcome] = []
        var syncErrors: [SyncError] = []

        await withTaskGroup(of: Result<FetchOutcome, SyncError>.self) { group in
            for snapshot in snapshots {
                group.addTask {
                    do {
                        let result: CalendarFetchResult
                        switch snapshot.provider {
                        case .google:
                            result = try await self.googleClient.fetchEvents(snapshot: snapshot)
                        case .microsoft:
                            result = try await self.microsoftClient.fetchEvents(snapshot: snapshot)
                        }
                        return .success((snapshot: snapshot, result: result))
                    } catch {
                        return .failure(.fetchFailed(accountID: snapshot.id, underlying: error))
                    }
                }
            }

            for await outcome in group {
                switch outcome {
                case .success(let pair): fetchOutcomes.append(pair)
                case .failure(let err): syncErrors.append(err)
                }
            }
        }

        logger.info("Fetched events from \(fetchOutcomes.count)/\(snapshots.count) account(s)")

        // Log fetch errors to the audit trail (fetch tasks only have snapshots,
        // not CalendarAccount objects, so we insert SyncAuditEntry directly).
        for error in syncErrors {
            if case .fetchFailed(let accountID, let underlying) = error {
                let name = snapshots.first(where: { $0.id == accountID })?.displayName ?? accountID.uuidString
                logger.error("Fetch failed for \(name): \(underlying.localizedDescription)")
                modelContext.insert(SyncAuditEntry(
                    action: .error,
                    sourceAccount: name,
                    targetAccount: "—",
                    eventSummary: "Event fetch",
                    details: underlying.localizedDescription
                ))
            }
        }

        // ------------------------------------------------------------------
        // 4. Update syncTokens and lastSyncDate for successfully fetched accounts
        // ------------------------------------------------------------------

        for (snapshot, result) in fetchOutcomes {
            if let account = accountsByID[snapshot.id] {
                if let token = result.syncToken {
                    account.syncToken = token
                }
                account.lastSyncDate = Date()
            }
        }

        // Build set of returned event IDs per account — used for deletion detection.
        // Cancelled events are excluded from the returned set so that downstream
        // deletion logic treats them as removed, deleting any previously-synced
        // copies on target calendars.
        var returnedEventIDsByAccount: [UUID: Set<String>] = [:]
        for (snapshot, result) in fetchOutcomes {
            returnedEventIDsByAccount[snapshot.id] = Set(
                result.events.filter { $0.status != .cancelled }.map(\.id)
            )
        }

        // ------------------------------------------------------------------
        // 5. Process events: anti-cascade, then propagation rules
        // ------------------------------------------------------------------

        var created = 0
        var updated = 0

        for (snapshot, result) in fetchOutcomes {
            guard let account = accountsByID[snapshot.id] else { continue }
            for event in result.events {

                // Skip cancelled events — deletions are detected below via
                // missing IDs in returnedEventIDsByAccount.
                guard event.status != .cancelled else { continue }

                // --- ANTI-CASCADE CHECK 1 ---
                // If this event's provider ID matches a targetEventID we recorded,
                // it is a copy WE created on this calendar. Skip it.
                if targetEventIDToRecord[event.id] != nil { continue }

                // --- ANTI-CASCADE CHECK 2 ---
                // Backup check via extended properties: if originAccountID is set
                // and points to a different account, this is someone else's copy.
                if let rawOriginAccountID = event.originAccountID,
                   let originUUID = UUID(uuidString: rawOriginAccountID),
                   originUUID != account.id {
                    continue
                }

                // --- PROPAGATION ---
                guard let rules = rulesBySource[account.id] else { continue }

                for rule in rules {
                    guard let targetAccount = accountsByID[rule.targetAccountID] else { continue }

                    let targetSnapshot = AccountSnapshot(
                        id: targetAccount.id,
                        provider: targetAccount.provider,
                        syncToken: targetAccount.syncToken,
                        displayName: targetAccount.displayName,
                        emailAddress: targetAccount.emailAddress,
                        calendarId: targetAccount.calendarId
                    )

                    let compositeKey = "\(account.id):\(event.id):\(targetAccount.id)"
                    let newFingerprint = EventFingerprinter.fingerprint(event)

                    if let existingRecord = compositeKeyToRecord[compositeKey] {
                        // UPDATE PATH: check fingerprint for actual changes
                        guard existingRecord.eventFingerprint != newFingerprint else { continue }

                        let copyEvent = buildCopyEvent(
                            from: event,
                            rule: rule,
                            sourceAccount: account
                        )
                        do {
                            switch targetAccount.provider {
                            case .google:
                                try await googleClient.updateEvent(
                                    account: targetSnapshot,
                                    eventID: existingRecord.targetEventID,
                                    event: copyEvent
                                )
                            case .microsoft:
                                try await microsoftClient.updateEvent(
                                    account: targetSnapshot,
                                    eventID: existingRecord.targetEventID,
                                    event: copyEvent
                                )
                            }
                            existingRecord.eventFingerprint = newFingerprint
                            existingRecord.lastModified = Date()
                            updated += 1
                            writeAuditEntry(
                                action: .update,
                                sourceAccount: account,
                                targetAccount: targetAccount,
                                eventSummary: event.summary
                            )
                        } catch {
                            syncErrors.append(.updateFailed(
                                originEventID: event.id,
                                targetAccountID: targetAccount.id,
                                underlying: error
                            ))
                            writeAuditEntry(
                                action: .error,
                                sourceAccount: account,
                                targetAccount: targetAccount,
                                eventSummary: event.summary,
                                details: error.localizedDescription
                            )
                        }

                    } else {
                        // CREATE PATH: no record exists yet
                        let copyEvent = buildCopyEvent(
                            from: event,
                            rule: rule,
                            sourceAccount: account
                        )
                        do {
                            let newTargetID: String
                            switch targetAccount.provider {
                            case .google:
                                newTargetID = try await googleClient.createEvent(
                                    account: targetSnapshot,
                                    event: copyEvent
                                )
                            case .microsoft:
                                newTargetID = try await microsoftClient.createEvent(
                                    account: targetSnapshot,
                                    event: copyEvent
                                )
                            }

                            let record = SyncedEventRecord(
                                originAccountID: account.id,
                                originEventID: event.id,
                                targetAccountID: targetAccount.id,
                                targetEventID: newTargetID,
                                lastModified: Date(),
                                eventFingerprint: newFingerprint
                            )
                            modelContext.insert(record)

                            // Keep in-memory indexes current so later events in
                            // this cycle do not re-create the same copy.
                            compositeKeyToRecord[compositeKey] = record
                            targetEventIDToRecord[newTargetID] = record
                            created += 1
                            writeAuditEntry(
                                action: .create,
                                sourceAccount: account,
                                targetAccount: targetAccount,
                                eventSummary: event.summary
                            )
                        } catch {
                            syncErrors.append(.createFailed(
                                originEventID: event.id,
                                targetAccountID: targetAccount.id,
                                underlying: error
                            ))
                            writeAuditEntry(
                                action: .error,
                                sourceAccount: account,
                                targetAccount: targetAccount,
                                eventSummary: event.summary,
                                details: error.localizedDescription
                            )
                        }
                    }
                }
            }
        }

        // ------------------------------------------------------------------
        // 6. Deletion: SyncedEventRecords whose origin event is gone
        // ------------------------------------------------------------------

        var deleted = 0

        for record in allRecords {
            // Only process records where we successfully fetched the origin account.
            // If the fetch failed for that account, we cannot confirm deletion.
            guard let returnedIDs = returnedEventIDsByAccount[record.originAccountID] else { continue }
            // If the origin event ID is still present, no deletion occurred.
            guard !returnedIDs.contains(record.originEventID) else { continue }

            let srcName = accountsByID[record.originAccountID]?.displayName ?? record.originAccountID.uuidString
            let tgtName = accountsByID[record.targetAccountID]?.displayName ?? record.targetAccountID.uuidString

            // The origin event is gone — delete its copy from the target account.
            if let targetAccount = accountsByID[record.targetAccountID] {
                let deleteSnapshot = AccountSnapshot(
                    id: targetAccount.id,
                    provider: targetAccount.provider,
                    syncToken: targetAccount.syncToken,
                    displayName: targetAccount.displayName,
                    emailAddress: targetAccount.emailAddress,
                    calendarId: targetAccount.calendarId
                )
                do {
                    switch targetAccount.provider {
                    case .google:
                        try await googleClient.deleteEvent(
                            account: deleteSnapshot,
                            eventID: record.targetEventID
                        )
                    case .microsoft:
                        try await microsoftClient.deleteEvent(
                            account: deleteSnapshot,
                            eventID: record.targetEventID
                        )
                    }
                    deleted += 1
                    modelContext.insert(SyncAuditEntry(
                        action: .delete,
                        sourceAccount: srcName,
                        targetAccount: tgtName,
                        eventSummary: record.originEventID
                    ))
                } catch {
                    syncErrors.append(.deleteFailed(
                        targetEventID: record.targetEventID,
                        targetAccountID: targetAccount.id,
                        underlying: error
                    ))
                    modelContext.insert(SyncAuditEntry(
                        action: .error,
                        sourceAccount: srcName,
                        targetAccount: tgtName,
                        eventSummary: record.originEventID,
                        details: error.localizedDescription
                    ))
                    record.deletionAttempts += 1
                    let maxDeletionAttempts = 5
                    if record.deletionAttempts >= maxDeletionAttempts {
                        logger.warning(
                            "Discarding SyncedEventRecord \(record.id) after \(record.deletionAttempts) failed deletion attempts (targetEventID: \(record.targetEventID)). Last error: \(error.localizedDescription)"
                        )
                        modelContext.delete(record)
                    } else {
                        // Do not delete the record — retry on the next sync cycle.
                    }
                    continue
                }
            }

            modelContext.delete(record)
        }

        // ------------------------------------------------------------------
        // 7. Persist all SwiftData mutations atomically
        // ------------------------------------------------------------------

        try pruneAuditLog()
        try modelContext.save()

        logger.info("Sync complete — \(created) created, \(updated) updated, \(deleted) deleted, \(syncErrors.count) error(s)")

        return SyncResult(
            eventsCreated: created,
            eventsUpdated: updated,
            eventsDeleted: deleted,
            errors: syncErrors,
            timestamp: Date()
        )
    }

    // MARK: - Private: Event Construction

    /// Builds the event payload to be written to the target calendar.
    ///
    /// For `.full` copy: carries all details and optionally appends a source
    /// annotation to the description. For `.busy` copy: strips all details,
    /// sets the title to "Busy". Both variants embed anti-cascade extended
    /// properties so future syncs can identify the copy.
    private func buildCopyEvent(
        from event: CalendarEvent,
        rule: SyncRule,
        sourceAccount: CalendarAccount
    ) -> CalendarEvent {
        let originAccountID = sourceAccount.id.uuidString
        let originEventID = event.id

        switch rule.copyType {
        case .full:
            var description = event.description
            if rule.includeSource {
                let annotation = "Source: \(sourceAccount.displayName)"
                description = description.map { "\($0)\n\n\(annotation)" } ?? annotation
            }
            return CalendarEvent(
                id: event.id,
                summary: event.summary,
                description: description,
                startDate: event.startDate,
                endDate: event.endDate,
                isAllDay: event.isAllDay,
                location: event.location,
                lastModified: event.lastModified,
                status: event.status,
                organizer: event.organizer,
                attendees: event.attendees,
                originAccountID: originAccountID,
                originEventID: originEventID
            )

        case .busy:
            return CalendarEvent(
                id: event.id,
                summary: "Busy",
                description: nil,
                startDate: event.startDate,
                endDate: event.endDate,
                isAllDay: event.isAllDay,
                location: nil,
                lastModified: event.lastModified,
                status: .confirmed,
                organizer: nil,
                attendees: [],
                originAccountID: originAccountID,
                originEventID: originEventID
            )

        case .none:
            // isEffective filters out .none rules; guard against accidental reach.
            return event
        }
    }

    // MARK: - Private: Audit Logging

    /// Inserts a `SyncAuditEntry` into the current model context.
    ///
    /// The entry is not persisted until the end-of-cycle `modelContext.save()` call,
    /// keeping all writes in a single atomic transaction.
    private func writeAuditEntry(
        action: SyncAuditAction,
        sourceAccount: CalendarAccount,
        targetAccount: CalendarAccount,
        eventSummary: String,
        details: String? = nil
    ) {
        let entry = SyncAuditEntry(
            action: action,
            sourceAccount: sourceAccount.displayName,
            targetAccount: targetAccount.displayName,
            eventSummary: eventSummary,
            details: details
        )
        modelContext.insert(entry)
    }

    /// Deletes `SyncAuditEntry` rows older than 30 days to prevent unbounded growth.
    private func pruneAuditLog() throws {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        let old = try modelContext.fetch(
            FetchDescriptor<SyncAuditEntry>(
                predicate: #Predicate { $0.timestamp < cutoff }
            )
        )
        for entry in old {
            modelContext.delete(entry)
        }
    }
}
