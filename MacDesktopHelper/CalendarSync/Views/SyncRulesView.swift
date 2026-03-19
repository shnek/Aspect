import SwiftUI
import SwiftData

// MARK: - SyncRulesView

/// Presents a source × target matrix where each cell configures how events
/// flow from one calendar account to another.
///
/// Each cell offers three choices (Full Copy / Busy Only / Do not sync) via
/// an in-cell Picker, plus a "Include source" checkbox when copying is active.
/// Changes write directly to the `SyncRule` SwiftData model; new rules are
/// inserted on demand when the user selects a non-none copy type for a pair
/// that has no rule yet.
struct SyncRulesView: View {

    // Fetch all enabled accounts so the matrix reflects what the user has set up.
    @Query(
        filter: #Predicate<CalendarAccount> { $0.isEnabled },
        sort: [SortDescriptor(\.displayName)]
    )
    private var accounts: [CalendarAccount]

    @Query private var rules: [SyncRule]
    @Environment(\.modelContext) private var modelContext

    // MARK: - Body

    var body: some View {
        Group {
            if accounts.isEmpty {
                ContentUnavailableView(
                    "No Accounts",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("Add calendar accounts in the Accounts tab first.")
                )
            } else {
                ScrollView([.horizontal, .vertical]) {
                    matrixGrid
                        .padding()
                }
            }
        }
        .navigationTitle("Sync Rules")
    }

    // MARK: - Matrix Grid

    private var matrixGrid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
            // Header row: target account names
            GridRow {
                // Corner cell
                Text("Source  \\  Target")
                    .font(.caption)
                    .bold()
                    .foregroundStyle(.secondary)
                    .frame(width: 150, alignment: .leading)

                ForEach(accounts) { target in
                    VStack(alignment: .center, spacing: 2) {
                        Text(target.displayName)
                            .font(.caption)
                            .bold()
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Text(target.provider.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 150)
                }
            }

            Divider()
                .gridCellUnsizedAxes(.horizontal)

            // One row per source account
            ForEach(accounts) { source in
                GridRow {
                    // Row header: source account
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.displayName)
                            .font(.caption)
                            .bold()
                            .lineLimit(2)
                        Text(source.provider.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 150, alignment: .leading)

                    ForEach(accounts) { target in
                        if source.id == target.id {
                            // Self-sync cell — disabled
                            Text("—")
                                .frame(width: 150)
                                .foregroundStyle(.tertiary)
                        } else {
                            RuleCellView(
                                sourceAccountID: source.id,
                                targetAccountID: target.id,
                                rules: rules
                            )
                            .frame(width: 150)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - RuleCellView

/// A single cell in the sync-rules matrix. Manages its own `SyncRule` record
/// via the shared `modelContext`, inserting a new one when the user first picks
/// a non-none copy type for a previously-unconfigured pair.
private struct RuleCellView: View {

    let sourceAccountID: UUID
    let targetAccountID: UUID
    /// All rules passed in from the parent query — avoids per-cell queries.
    let rules: [SyncRule]

    @Environment(\.modelContext) private var modelContext

    // MARK: - Derived

    private var rule: SyncRule? {
        rules.first {
            $0.sourceAccountID == sourceAccountID && $0.targetAccountID == targetAccountID
        }
    }

    // MARK: - Bindings

    private var copyTypeBinding: Binding<CopyType> {
        Binding(
            get: { rule?.copyType ?? .none },
            set: { setCopyType($0) }
        )
    }

    private var includeSourceBinding: Binding<Bool> {
        Binding(
            get: { rule?.includeSource ?? false },
            set: { rule?.includeSource = $0 }
        )
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: copyTypeBinding) {
                ForEach(CopyType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            if rule?.isEffective == true {
                Toggle("Include source", isOn: includeSourceBinding)
                    .font(.caption2)
                    .toggleStyle(.checkbox)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(.background.secondary)
        )
    }

    // MARK: - Actions

    private func setCopyType(_ type: CopyType) {
        if let existing = rule {
            existing.copyType = type
        } else if type != .none {
            // First time this pair is configured — create the rule.
            let newRule = SyncRule(
                sourceAccountID: sourceAccountID,
                targetAccountID: targetAccountID,
                copyType: type,
                includeSource: false,
                isEnabled: true
            )
            modelContext.insert(newRule)
        }
        // type == .none with no existing rule: nothing to do.
    }
}
