import SwiftUI
import SwiftData

// MARK: - SyncStatusView

/// Displays the current sync status, controls automatic sync, shows the
/// last 10 sync results in a history list, and provides an expandable
/// audit log of individual sync operations.
struct SyncStatusView: View {

    @Environment(SyncScheduler.self) private var scheduler

    // MARK: - SwiftData

    @Query(sort: [SortDescriptor(\SyncAuditEntry.timestamp, order: .reverse), SortDescriptor(\SyncAuditEntry.id, order: .reverse)])
    private var auditEntries: [SyncAuditEntry]

    // MARK: - State

    @State private var isAuditLogExpanded: Bool = false

    // MARK: - Body

    var body: some View {
        @Bindable var scheduler = scheduler

        Form {
            statusSection(scheduler: scheduler)
            controlsSection(scheduler: scheduler)
            if !scheduler.syncHistory.isEmpty {
                historySection(scheduler: scheduler)
            }
            auditLogSection()
        }
        .formStyle(.grouped)
        .navigationTitle("Sync Status")
    }

    // MARK: - Sections

    @ViewBuilder
    private func statusSection(scheduler: SyncScheduler) -> some View {
        Section("Status") {
            LabeledContent("Last Sync") {
                if let last = scheduler.lastSyncDate {
                    Text(last, style: .relative)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Never")
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("Next Sync") {
                if scheduler.isAutoSyncEnabled {
                    if let next = scheduler.nextSyncDate {
                        Text(next, style: .relative)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Pending first sync")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Auto sync disabled")
                        .foregroundStyle(.secondary)
                }
            }

            if let result = scheduler.lastSyncResult {
                LabeledContent("Last Result") {
                    Text(resultSummary(result))
                        .foregroundStyle(.secondary)
                }
            }

            if let error = scheduler.syncError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func controlsSection(scheduler: SyncScheduler) -> some View {
        @Bindable var scheduler = scheduler
        Section("Controls") {
            Toggle("Automatic Sync (every 15 min)", isOn: $scheduler.isAutoSyncEnabled)

            Button {
                Task { await scheduler.syncNow() }
            } label: {
                Label(
                    scheduler.isSyncing ? "Syncing..." : "Sync Now",
                    systemImage: "arrow.clockwise"
                )
            }
            .disabled(scheduler.isSyncing)
        }
    }

    @ViewBuilder
    private func historySection(scheduler: SyncScheduler) -> some View {
        Section("Sync History (last \(scheduler.syncHistory.count))") {
            ForEach(scheduler.syncHistory, id: \.id) { result in
                HStack(spacing: 8) {
                    Text(result.timestamp, style: .time)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)

                    Text(resultSummary(result))
                        .font(.caption)

                    Spacer()

                    if !result.errors.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                            .help("\(result.errors.count) error(s)")
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func auditLogSection() -> some View {
        Section {
            DisclosureGroup(
                isExpanded: $isAuditLogExpanded,
                content: {
                    if auditEntries.isEmpty {
                        Text("No audit entries yet.")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    } else {
                        ForEach(Array(auditEntries.prefix(100)), id: \.id) { entry in
                            auditEntryRow(entry)
                        }
                    }
                },
                label: {
                    Label(
                        "Audit Log (\(auditEntries.count) entries)",
                        systemImage: "doc.text.magnifyingglass"
                    )
                }
            )
        }
    }

    @ViewBuilder
    private func auditEntryRow(_ entry: SyncAuditEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: auditActionIcon(entry.auditAction))
                    .foregroundStyle(auditActionColor(entry.auditAction))
                    .font(.caption)
                    .frame(width: 14)
                Text(entry.eventSummary)
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
                Text(entry.timestamp, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text("\(entry.sourceAccount) \u{2192} \(entry.targetAccount)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let details = entry.details {
                Text(details)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Helpers

    private func resultSummary(_ result: SyncResult) -> String {
        "\(result.eventsCreated) created, \(result.eventsUpdated) updated, \(result.eventsDeleted) deleted"
    }

    private func auditActionIcon(_ action: SyncAuditAction) -> String {
        switch action {
        case .create: return "plus.circle.fill"
        case .update: return "arrow.triangle.2.circlepath"
        case .delete: return "minus.circle.fill"
        case .error:  return "exclamationmark.triangle.fill"
        }
    }

    private func auditActionColor(_ action: SyncAuditAction) -> Color {
        switch action {
        case .create: return .green
        case .update: return .blue
        case .delete: return .orange
        case .error:  return .red
        }
    }
}
