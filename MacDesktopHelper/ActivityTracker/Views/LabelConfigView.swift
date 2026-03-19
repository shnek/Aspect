import SwiftUI
import SwiftData
import AppKit

// MARK: - Color Hex Extension

private extension Color {
    /// Initialises a `Color` from a CSS-style hex string (e.g. `"#FF5733"` or `"FF5733"`).
    /// Returns `nil` when the string cannot be parsed.
    init?(hex: String) {
        let hex = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8)  & 0xFF) / 255
        let b = Double(value         & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    /// Returns a 6-digit uppercase hex string (e.g. `"FF5733"`) for this color.
    /// Returns `nil` if the color cannot be resolved to sRGB components.
    func toHex() -> String? {
        guard let cgColor = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(cgColor.redComponent   * 255)
        let g = Int(cgColor.greenComponent * 255)
        let b = Int(cgColor.blueComponent  * 255)
        return String(format: "%02X%02X%02X", r, g, b)
    }
}

// MARK: - LabelConfigView

struct LabelConfigView: View {

    // MARK: - Environment

    @Environment(ActivityCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \LabelRule.priority, order: .reverse)
    private var rules: [LabelRule]

    // MARK: - State

    @State private var showingAddSheet = false
    @State private var ruleToEdit: LabelRule?

    // Test resolution
    @State private var testBundleID: String = ""
    @State private var testWindowTitle: String = ""
    @State private var resolvedLabel: String?

    // MARK: - Computed

    private var existingLabels: [String] {
        Array(Set(rules.map(\.label))).sorted()
    }

    private var groupedRules: [(label: String, rules: [LabelRule])] {
        let grouped = Dictionary(grouping: rules, by: \.label)
        return grouped
            .map { (label: $0.key, rules: $0.value.sorted { $0.priority > $1.priority }) }
            .sorted { $0.label < $1.label }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            rulesList
            Divider()
            testResolutionFooter
        }
        .navigationTitle("Label Rules")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingAddSheet = true
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            LabelRuleFormView(
                existingLabels: existingLabels,
                onSave: { newRule in
                    modelContext.insert(newRule)
                    coordinator.labelManager.invalidateCache()
                    showingAddSheet = false
                },
                onCancel: { showingAddSheet = false }
            )
        }
        .sheet(item: $ruleToEdit) { rule in
            LabelRuleFormView(
                existingRule: rule,
                existingLabels: existingLabels,
                onSave: { _ in
                    coordinator.labelManager.invalidateCache()
                    ruleToEdit = nil
                },
                onCancel: { ruleToEdit = nil }
            )
        }
    }

    // MARK: - Rules List

    private var rulesList: some View {
        List {
            if groupedRules.isEmpty {
                ContentUnavailableView(
                    "No Label Rules",
                    systemImage: "tag",
                    description: Text("Add rules to automatically categorize your activity sessions.")
                )
            } else {
                ForEach(groupedRules, id: \.label) { group in
                    Section(group.label) {
                        ForEach(group.rules) { rule in
                            RuleRowView(rule: rule) {
                                ruleToEdit = rule
                            }
                        }
                        .onDelete { offsets in
                            deleteRules(in: group.rules, at: offsets)
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    // MARK: - Test Footer

    private var testResolutionFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Test Rule Resolution")
                .font(.headline)

            HStack(spacing: 8) {
                TextField("Bundle ID (e.g. com.apple.Safari)", text: $testBundleID)
                    .textFieldStyle(.roundedBorder)
                TextField("Window title", text: $testWindowTitle)
                    .textFieldStyle(.roundedBorder)
                Button("Resolve") {
                    resolvedLabel = coordinator.labelManager.resolveLabel(
                        bundleID: testBundleID,
                        windowTitle: testWindowTitle
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(testBundleID.isEmpty)
            }

            if let resolved = resolvedLabel {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Resolved label:")
                        .foregroundStyle(.secondary)
                    Text(resolved)
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Helpers

    private func deleteRules(in group: [LabelRule], at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(group[index])
        }
        coordinator.labelManager.invalidateCache()
    }
}

// MARK: - RuleRowView

private struct RuleRowView: View {

    let rule: LabelRule
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    MatchTypeBadge(matchType: rule.matchType)
                    Text(rule.matchValue)
                        .font(.system(.subheadline, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let scopedBundle = rule.appBundleID, !scopedBundle.isEmpty {
                    Text("Scoped to: \(scopedBundle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text("Priority \(rule.priority)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Edit") { onEdit() }
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - MatchTypeBadge

private struct MatchTypeBadge: View {

    let matchType: MatchType

    var body: some View {
        Text(matchType == .bundleID ? "Bundle ID" : "Regex")
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundStyle(matchType == .bundleID ? Color.blue : Color.purple)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                (matchType == .bundleID ? Color.blue : Color.purple).opacity(0.12),
                in: RoundedRectangle(cornerRadius: 4)
            )
    }
}

// MARK: - LabelRuleFormView

private struct LabelRuleFormView: View {

    // MARK: - Configuration

    /// When non-nil, form is in edit mode and mutates this rule in-place.
    var existingRule: LabelRule?
    let existingLabels: [String]
    let onSave: (LabelRule) -> Void
    let onCancel: () -> Void

    // MARK: - Form State

    @State private var labelText: String = ""
    @State private var matchType: MatchType = .bundleID
    @State private var matchValue: String = ""
    @State private var appBundleIDScope: String = ""
    @State private var priority: Int = 0
    @State private var showSuggestions: Bool = false
    @State private var selectedColor: Color = .blue

    // MARK: - Computed

    private var filteredSuggestions: [String] {
        guard !labelText.isEmpty else { return [] }
        return existingLabels
            .filter { $0.localizedCaseInsensitiveContains(labelText) && $0 != labelText }
            .prefix(5)
            .map { $0 }
    }

    private var isRegexValid: Bool {
        guard matchType == .windowTitleRegex, !matchValue.isEmpty else { return true }
        return (try? Regex(matchValue)) != nil
    }

    private var canSave: Bool {
        !labelText.trimmingCharacters(in: .whitespaces).isEmpty &&
        !matchValue.trimmingCharacters(in: .whitespaces).isEmpty &&
        isRegexValid
    }

    // MARK: - Init

    init(
        existingRule: LabelRule? = nil,
        existingLabels: [String],
        onSave: @escaping (LabelRule) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingRule = existingRule
        self.existingLabels = existingLabels
        self.onSave = onSave
        self.onCancel = onCancel

        if let rule = existingRule {
            _labelText = State(initialValue: rule.label)
            _matchType = State(initialValue: rule.matchType)
            _matchValue = State(initialValue: rule.matchValue)
            _appBundleIDScope = State(initialValue: rule.appBundleID ?? "")
            _priority = State(initialValue: rule.priority)
            if let hex = rule.colorHex, let color = Color(hex: hex) {
                _selectedColor = State(initialValue: color)
            }
        }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(existingRule == nil ? "Add Label Rule" : "Edit Label Rule")
                    .font(.headline)
                Spacer()
            }
            .padding()

            Divider()

            // Form
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    labelField
                    colorField
                    matchTypeField
                    matchValueField
                    if matchType == .windowTitleRegex {
                        appScopeField
                    }
                    priorityField
                }
                .padding()
            }

            Divider()

            // Buttons
            HStack {
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.escape)
                Spacer()
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
                    .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 440, height: matchType == .windowTitleRegex ? 480 : 440)
    }

    // MARK: - Form Fields

    private var labelField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Label")
                .font(.subheadline)
                .fontWeight(.medium)

            TextField("e.g. Coding, Meetings, Email", text: $labelText)
                .textFieldStyle(.roundedBorder)
                .onChange(of: labelText) {
                    showSuggestions = !filteredSuggestions.isEmpty
                }

            if showSuggestions && !filteredSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(filteredSuggestions, id: \.self) { suggestion in
                        Button {
                            labelText = suggestion
                            showSuggestions = false
                        } label: {
                            Text(suggestion)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        if suggestion != filteredSuggestions.last {
                            Divider()
                        }
                    }
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.separator, lineWidth: 1)
                )
            }
        }
    }

    private var colorField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Label Color")
                .font(.subheadline)
                .fontWeight(.medium)
            ColorPicker("Color", selection: $selectedColor, supportsOpacity: false)
                .labelsHidden()
        }
    }

    private var matchTypeField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Match Type")
                .font(.subheadline)
                .fontWeight(.medium)
            Picker("Match Type", selection: $matchType) {
                Text("Bundle ID").tag(MatchType.bundleID)
                Text("Window Title Regex").tag(MatchType.windowTitleRegex)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var matchValueField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Match Value")
                .font(.subheadline)
                .fontWeight(.medium)

            HStack {
                TextField(
                    matchType == .bundleID
                        ? "e.g. com.apple.Xcode"
                        : "e.g. .*\\.swift|GitHub",
                    text: $matchValue
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

                if !matchValue.isEmpty {
                    Image(systemName: isRegexValid ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(isRegexValid ? .green : .red)
                }
            }

            if matchType == .windowTitleRegex && !matchValue.isEmpty && !isRegexValid {
                Text("Invalid regular expression")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var appScopeField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("App Scope (Optional)")
                .font(.subheadline)
                .fontWeight(.medium)
            TextField("Optional: limit to app bundle ID", text: $appBundleIDScope)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            Text("Leave empty to match across all apps.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var priorityField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Priority")
                .font(.subheadline)
                .fontWeight(.medium)
            HStack {
                Stepper("Priority: \(priority)", value: $priority, in: 0...100)
                Text("\(priority)")
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 32, alignment: .trailing)
            }
            Text("Higher priority rules are evaluated first.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Actions

    private func save() {
        let scopeBundle = appBundleIDScope.trimmingCharacters(in: .whitespaces)
        let hexColor = selectedColor.toHex()

        if let existing = existingRule {
            existing.label = labelText.trimmingCharacters(in: .whitespaces)
            existing.matchType = matchType
            existing.matchValue = matchValue.trimmingCharacters(in: .whitespaces)
            existing.appBundleID = scopeBundle.isEmpty ? nil : scopeBundle
            existing.priority = priority
            existing.colorHex = hexColor
            onSave(existing)
        } else {
            let rule = LabelRule(
                label: labelText.trimmingCharacters(in: .whitespaces),
                matchType: matchType,
                matchValue: matchValue.trimmingCharacters(in: .whitespaces),
                appBundleID: scopeBundle.isEmpty ? nil : scopeBundle,
                priority: priority,
                colorHex: hexColor
            )
            onSave(rule)
        }
    }
}
