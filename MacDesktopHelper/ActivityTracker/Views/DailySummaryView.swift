import SwiftUI
import SwiftData
import Charts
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

    /// Returns a 6-digit uppercase hex string (e.g. `"FF5733"`) for this color,
    /// resolving against the light appearance. Returns `nil` if resolution fails.
    func toHex() -> String? {
        guard let cgColor = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(cgColor.redComponent   * 255)
        let g = Int(cgColor.greenComponent * 255)
        let b = Int(cgColor.blueComponent  * 255)
        return String(format: "%02X%02X%02X", r, g, b)
    }
}

// MARK: - Duration Formatting

private func formatDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return "\(hours)h \(minutes)m"
    } else if minutes > 0 {
        return "\(minutes)m \(secs)s"
    } else {
        return "\(secs)s"
    }
}

// MARK: - Label Color

private func labelColor(for label: String) -> Color {
    let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .red, .yellow]
    let index = abs(label.hashValue) % palette.count
    return palette[index]
}

// MARK: - LabelStat

private struct LabelStat: Identifiable {
    var id: String { label }
    let label: String
    let seconds: Double
    let percentage: Double
    let color: Color
}

// MARK: - DailySummaryView

/// Shell view that owns date navigation state and delegates data display to
/// `DailySummaryContent`, which is re-keyed on `selectedDate` so its @Query
/// always reflects the chosen day.
struct DailySummaryView: View {

    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())

    var body: some View {
        DailySummaryContent(date: selectedDate, selectedDate: $selectedDate)
            // Re-instantiate the child (and its @Query) whenever the date changes.
            .id(selectedDate)
    }
}

// MARK: - DailySummaryContent

/// Inner view that owns the @Query scoped to `date`. Re-created by parent
/// whenever `date` changes via `.id()`, ensuring the predicate stays correct.
private struct DailySummaryContent: View {

    // MARK: - SwiftData

    @Environment(\.modelContext) private var modelContext

    @Query private var sessions: [ActivitySession]
    @Query private var labelRules: [LabelRule]

    // MARK: - Properties

    let date: Date
    @Binding var selectedDate: Date

    @State private var expandedLabels: Set<String> = []
    @State private var expandedApps: Set<String> = []

    // Edit label sheet state
    @State private var editContext: (label: String, appName: String, title: String)?
    @State private var editLabelText: String = ""

    // Date picker popover state
    @State private var showingDatePicker = false

    // MARK: - Init

    init(date: Date, selectedDate: Binding<Date>) {
        self.date = date
        self._selectedDate = selectedDate

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start

        _sessions = Query(
            filter: #Predicate<ActivitySession> { s in
                s.startTime >= start && s.startTime < end
            },
            sort: \.startTime
        )
        _labelRules = Query()
    }

    // MARK: - Computed

    private var nonIdleSessions: [ActivitySession] {
        sessions.filter { !$0.isIdle }
    }

    private var idleSessions: [ActivitySession] {
        sessions.filter { $0.isIdle }
    }

    private var totalTrackedSeconds: Double {
        sessions.reduce(0) { $0 + $1.effectiveDuration }
    }

    private var totalIdleSeconds: Double {
        idleSessions.reduce(0) { $0 + $1.effectiveDuration }
    }

    private var totalActiveSeconds: Double {
        nonIdleSessions.reduce(0) { $0 + $1.effectiveDuration }
    }

    private var labelStats: [LabelStat] {
        let grouped = Dictionary(grouping: nonIdleSessions, by: \.label)
        let totals = grouped.mapValues { group in
            group.reduce(0) { $0 + $1.effectiveDuration }
        }
        let colorMap = labelColorMap
        return totals
            .map { label, seconds in
                LabelStat(
                    label: label,
                    seconds: seconds,
                    percentage: totalActiveSeconds > 0 ? seconds / totalActiveSeconds * 100 : 0,
                    color: colorMap[label] ?? labelColor(for: label)
                )
            }
            .sorted { $0.seconds > $1.seconds }
    }

    private var isToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }

    /// Maps label names to their user-assigned colors, using the first rule
    /// that has a `colorHex` set for each label.
    private var labelColorMap: [String: Color] {
        var map: [String: Color] = [:]
        for rule in labelRules {
            if let hex = rule.colorHex, !hex.isEmpty, map[rule.label] == nil {
                if let color = Color(hex: hex) {
                    map[rule.label] = color
                }
            }
        }
        return map
    }

    // MARK: - Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                chartSection
                if !labelStats.isEmpty {
                    breakdownTable
                }
                summaryFooter
            }
            .padding()
        }
        .navigationTitle("Daily Summary")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    shiftDate(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }

                Button {
                    showingDatePicker.toggle()
                } label: {
                    Text(selectedDate, style: .date)
                        .font(.subheadline)
                }
                .popover(isPresented: $showingDatePicker) {
                    DatePicker(
                        "Date",
                        selection: $selectedDate,
                        in: ...Date(),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding()
                }

                Button {
                    shiftDate(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(isToday)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await exportCSV() }
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .disabled(labelStats.isEmpty)
            }
        }
        .sheet(isPresented: Binding(
            get: { editContext != nil },
            set: { if !$0 { editContext = nil } }
        )) {
            if let ctx = editContext {
                EditLabelSheet(
                    labelText: $editLabelText,
                    onSave: {
                        updateLabel(label: ctx.label, appName: ctx.appName, windowTitle: ctx.title, newLabel: editLabelText)
                        editContext = nil
                    },
                    onCancel: { editContext = nil }
                )
            }
        }
    }

    // MARK: - Chart Section

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Time Per Label")
                .font(.title3)
                .fontWeight(.semibold)

            if labelStats.isEmpty {
                ContentUnavailableView(
                    "No Data",
                    systemImage: "chart.bar",
                    description: Text("No tracked sessions for this day.")
                )
                .frame(height: 200)
            } else {
                Chart(labelStats) { stat in
                    BarMark(
                        x: .value("Label", stat.label),
                        y: .value("Duration", stat.seconds)
                    )
                    .foregroundStyle(stat.color)
                    .cornerRadius(4)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic) { value in
                        AxisValueLabel {
                            if let label = value.as(String.self) {
                                Text(label)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let seconds = value.as(Double.self) {
                                Text(formatDuration(seconds))
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 200)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Breakdown Table

    private var breakdownTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Breakdown")
                .font(.title3)
                .fontWeight(.semibold)

            VStack(spacing: 0) {
                // Header
                HStack {
                    Text("Label")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Duration")
                        .frame(width: 100, alignment: .trailing)
                    Text("Share")
                        .frame(width: 70, alignment: .trailing)
                }
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Divider()

                ForEach(labelStats) { stat in
                    labelRow(stat: stat)

                    if stat.id != labelStats.last?.id {
                        Divider()
                            .padding(.horizontal, 12)
                    }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder
    private func labelRow(stat: LabelStat) -> some View {
        let isExpanded = expandedLabels.contains(stat.label)
        let appsForLabel = appStats(for: stat.label)

        VStack(spacing: 0) {
            Button {
                if isExpanded {
                    expandedLabels.remove(stat.label)
                } else {
                    expandedLabels.insert(stat.label)
                }
            } label: {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 10)
                        Circle()
                            .fill(stat.color)
                            .frame(width: 10, height: 10)
                        Text(stat.label)
                            .fontWeight(.medium)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(formatDuration(stat.seconds))
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 100, alignment: .trailing)

                    Text(String(format: "%.1f%%", stat.percentage))
                        .foregroundStyle(.secondary)
                        .frame(width: 70, alignment: .trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(appsForLabel, id: \.appName) { appStat in
                    Divider().padding(.horizontal, 12)
                    appRow(appStat: appStat, labelKey: stat.label)
                }
            }
        }
    }

    @ViewBuilder
    private func appRow(appStat: AppStat, labelKey: String) -> some View {
        let key = "\(labelKey)/\(appStat.appName)"
        let isExpanded = expandedApps.contains(key)
        let titles = windowStats(for: labelKey, appName: appStat.appName)

        VStack(spacing: 0) {
            Button {
                if isExpanded {
                    expandedApps.remove(key)
                } else {
                    expandedApps.insert(key)
                }
            } label: {
                HStack {
                    HStack(spacing: 6) {
                        Spacer().frame(width: 22)
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 10)
                        Text(appStat.appName)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(formatDuration(appStat.seconds))
                        .font(.system(.subheadline, design: .monospaced))
                        .frame(width: 100, alignment: .trailing)

                    Spacer().frame(width: 70)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(titles, id: \.title) { windowStat in
                    Divider().padding(.horizontal, 12)
                    windowRow(windowStat: windowStat, label: labelKey, appName: appStat.appName)
                }
            }
        }
    }

    @ViewBuilder
    private func windowRow(windowStat: WindowStat, label: String, appName: String) -> some View {
        HStack {
            HStack(spacing: 6) {
                Spacer().frame(width: 46)
                Text(windowStat.title.isEmpty ? "(no title)" : windowStat.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(formatDuration(windowStat.seconds))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .trailing)

            Spacer().frame(width: 70)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .contextMenu {
            Button("Edit Label...") {
                editContext = (label: label, appName: appName, title: windowStat.title)
                editLabelText = label
            }
            Divider()
            Button("Delete", role: .destructive) {
                deleteSessions(label: label, appName: appName, windowTitle: windowStat.title)
            }
        }
    }

    // MARK: - Drill-down Data Helpers

    private struct AppStat {
        let appName: String
        let seconds: Double
    }

    private struct WindowStat {
        let title: String
        let seconds: Double
    }

    private func appStats(for label: String) -> [AppStat] {
        let filtered = nonIdleSessions.filter { $0.label == label }
        let grouped = Dictionary(grouping: filtered, by: \.appName)
        return grouped
            .map { AppStat(appName: $0.key, seconds: $0.value.reduce(0) { $0 + $1.effectiveDuration }) }
            .sorted { $0.seconds > $1.seconds }
    }

    private func windowStats(for label: String, appName: String) -> [WindowStat] {
        let filtered = nonIdleSessions.filter { $0.label == label && $0.appName == appName }
        let grouped = Dictionary(grouping: filtered, by: \.windowTitle)
        return grouped
            .map { WindowStat(title: $0.key, seconds: $0.value.reduce(0) { $0 + $1.effectiveDuration }) }
            .sorted { $0.seconds > $1.seconds }
    }

    // MARK: - Summary Footer

    private var summaryFooter: some View {
        HStack(spacing: 0) {
            SummaryStatView(
                title: "Total Tracked",
                value: formatDuration(totalTrackedSeconds),
                icon: "clock.fill",
                color: .blue
            )
            Divider().frame(height: 40)
            SummaryStatView(
                title: "Active",
                value: formatDuration(totalActiveSeconds),
                icon: "bolt.fill",
                color: .green
            )
            Divider().frame(height: 40)
            SummaryStatView(
                title: "Idle",
                value: formatDuration(totalIdleSeconds),
                icon: "moon.fill",
                color: .orange
            )
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Session Edit / Delete

    private func deleteSessions(label: String, appName: String, windowTitle: String) {
        let toDelete = nonIdleSessions.filter {
            $0.label == label && $0.appName == appName && $0.windowTitle == windowTitle
        }
        for session in toDelete {
            modelContext.delete(session)
        }
    }

    private func updateLabel(label: String, appName: String, windowTitle: String, newLabel: String) {
        let trimmed = newLabel.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let toUpdate = nonIdleSessions.filter {
            $0.label == label && $0.appName == appName && $0.windowTitle == windowTitle
        }
        for session in toUpdate {
            session.label = trimmed
        }
    }

    // MARK: - Helpers

    private func shiftDate(by days: Int) {
        if let newDate = Calendar.current.date(byAdding: .day, value: days, to: selectedDate) {
            selectedDate = Calendar.current.startOfDay(for: newDate)
        }
    }

    // MARK: - CSV Export

    @MainActor
    private func exportCSV() async {
        let panel = NSSavePanel()
        panel.title = "Export Activity as CSV"
        panel.nameFieldStringValue = "activity-\(csvDateString(date)).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true

        let response: NSApplication.ModalResponse
        if let window = NSApp.keyWindow {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }

        guard response == .OK, let url = panel.url else { return }

        var lines = ["Date,Label,Duration (hours),Duration (minutes),Duration (formatted)"]
        let dateStr = csvDateString(date)
        for stat in labelStats {
            let hours = String(format: "%.4f", stat.seconds / 3600)
            let minutes = String(format: "%.2f", stat.seconds / 60)
            let formatted = formatDuration(stat.seconds)
            lines.append("\(csvEscaped(dateStr)),\(csvEscaped(stat.label)),\(csvEscaped(hours)),\(csvEscaped(minutes)),\(csvEscaped(formatted))")
        }
        let content = lines.joined(separator: "\n")

        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Export Failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            if let window = NSApp.keyWindow {
                alert.beginSheetModal(for: window) { _ in }
            } else {
                alert.runModal()
            }
        }
    }

    /// Wraps a CSV field in double quotes and escapes any internal double quotes
    /// per RFC 4180 (doubles them). Applied to every field so commas and
    /// newlines inside label names cannot corrupt the output structure.
    private func csvEscaped(_ field: String) -> String {
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private func csvDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - EditLabelSheet

private struct EditLabelSheet: View {

    @Binding var labelText: String
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Edit Label")
                    .font(.headline)
                Spacer()
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("New Label")
                    .font(.subheadline)
                    .fontWeight(.medium)
                TextField("Label", text: $labelText)
                    .textFieldStyle(.roundedBorder)
            }
            .padding()

            Divider()

            HStack {
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.escape)
                Spacer()
                Button("Save") { onSave() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
                    .disabled(labelText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 320)
    }
}

// MARK: - SummaryStatView

private struct SummaryStatView: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.title3)
            Text(value)
                .font(.headline)
                .monospacedDigit()
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
