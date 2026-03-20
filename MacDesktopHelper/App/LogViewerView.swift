import SwiftUI
import OSLog
import AppKit
import Observation

// MARK: - LogEntry

/// A single log entry fetched from the unified logging system.
struct LogEntry: Identifiable {
    let id: UUID
    let timestamp: Date
    let category: String
    let level: OSLogEntryLog.Level
    let message: String
}

// MARK: - Level Helpers

private func levelColor(_ level: OSLogEntryLog.Level) -> Color {
    switch level {
    case .undefined, .debug: return .secondary
    case .info:               return .primary
    case .notice:             return .blue
    case .error:              return .orange
    case .fault:              return .red
    @unknown default:         return .primary
    }
}

private func levelIcon(_ level: OSLogEntryLog.Level) -> String {
    switch level {
    case .undefined:  return "circle"
    case .debug:      return "ant"
    case .info:       return "info.circle"
    case .notice:     return "bell"
    case .error:      return "exclamationmark.triangle"
    case .fault:      return "xmark.octagon.fill"
    @unknown default: return "circle"
    }
}

private func levelLabel(_ level: OSLogEntryLog.Level) -> String {
    switch level {
    case .undefined: return "Undefined"
    case .debug:     return "Debug"
    case .info:      return "Info"
    case .notice:    return "Notice"
    case .error:     return "Error"
    case .fault:     return "Fault"
    @unknown default: return "Unknown"
    }
}

// MARK: - LogViewerViewModel

/// Fetches and filters log entries from the os_log unified store for subsystem `com.aspect.app`.
///
/// Marked `@MainActor` so all stored properties are safe for direct SwiftUI binding.
/// The expensive `OSLogStore` work is offloaded via a detached task.
@Observable
@MainActor
final class LogViewerViewModel {

    // MARK: - Observable State

    var entries: [LogEntry] = []
    var isLoading: Bool = false
    var loadError: String?
    var filterLevel: OSLogEntryLog.Level? = nil
    var filterCategory: String? = nil
    var searchText: String = ""

    // MARK: - Constants

    static let knownCategories: [String] = [
        "AppDelegate",
        "Permissions",
        "WindowObserver",
        "ActivitySessionManager",
        "ActivityCoordinator",
        "DailySummaryGenerator",
        "LabelManager"
    ]

    private nonisolated static let pageSize = 500
    private nonisolated static let subsystem = "com.aspect.app"

    // MARK: - Derived

    var filteredEntries: [LogEntry] {
        entries.filter { entry in
            if let level = filterLevel, entry.level != level { return false }
            if let category = filterCategory, entry.category != category { return false }
            if !searchText.isEmpty,
               !entry.message.localizedCaseInsensitiveContains(searchText) { return false }
            return true
        }
    }

    // MARK: - Load

    /// Fetches log entries from the local OSLogStore.
    ///
    /// - Parameter appending: When `true`, loads another page on top of existing entries.
    func load(appending: Bool = false) {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil

        let currentCount = entries.count
        let targetCount = appending ? currentCount + Self.pageSize : Self.pageSize

        Task.detached(priority: .userInitiated) {
            do {
                let store = try OSLogStore.local()
                let position = store.position(timeIntervalSinceLatestBoot: -(86400 * 7))
                let predicate = NSPredicate(format: "subsystem == %@", Self.subsystem)

                let raw = try store.getEntries(
                    at: position,
                    matching: predicate
                )

                var fetched: [LogEntry] = []
                for entry in raw {
                    guard let logEntry = entry as? OSLogEntryLog else { continue }
                    fetched.append(LogEntry(
                        id: UUID(),
                        timestamp: logEntry.date,
                        category: logEntry.category,
                        level: logEntry.level,
                        message: logEntry.composedMessage
                    ))
                }

                // Take the last `targetCount` entries (most recent)
                let trimmed = fetched.count > targetCount
                    ? Array(fetched.suffix(targetCount))
                    : fetched

                await MainActor.run {
                    self.entries = trimmed
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.loadError = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    // MARK: - Export

    /// Copies all filtered log entries to the system clipboard as plain text.
    func copyToClipboard() {
        let formatter = ISO8601DateFormatter()
        let text = filteredEntries.map { entry in
            "[\(formatter.string(from: entry.timestamp))] [\(entry.category)] [\(levelLabel(entry.level))] \(entry.message)"
        }.joined(separator: "\n")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - LogViewerView

/// Displays a live, filterable table of os_log entries from the `com.aspect.app` subsystem.
struct LogViewerView: View {

    // MARK: - State

    @State private var viewModel = LogViewerViewModel()
    @State private var tableSelection: LogEntry.ID? = nil

    // MARK: - Body

    var body: some View {
        ZStack {
            logTable

            if viewModel.isLoading && viewModel.entries.isEmpty {
                ProgressView("Loading logs…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
            }
        }
        .overlay(alignment: .top) {
            if let error = viewModel.loadError {
                errorBanner(error)
            }
        }
        .safeAreaInset(edge: .bottom) {
            loadMoreBar
        }
        .toolbar {
            toolbarContent
        }
        .navigationTitle("Logs")
        .task {
            viewModel.load()
        }
    }

    // MARK: - Log Table

    private var logTable: some View {
        Table(viewModel.filteredEntries, selection: $tableSelection) {
            TableColumn("Timestamp") { entry in
                Text(entry.timestamp.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3))))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 140, ideal: 160, max: 180)

            TableColumn("Category") { entry in
                Text(entry.category)
                    .font(.system(.caption, design: .monospaced))
            }
            .width(min: 90, ideal: 110, max: 150)

            TableColumn("Level") { entry in
                Label(levelLabel(entry.level), systemImage: levelIcon(entry.level))
                    .font(.caption)
                    .foregroundStyle(levelColor(entry.level))
                    .labelStyle(.iconOnly)
                    .help(levelLabel(entry.level))
            }
            .width(min: 40, ideal: 50, max: 60)

            TableColumn("Message") { entry in
                Text(entry.message)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(levelColor(entry.level))
                    .lineLimit(1)
                    .help(entry.message)
            }
        }
    }

    // MARK: - Load More Bar

    private var loadMoreBar: some View {
        HStack {
            Text("\(viewModel.filteredEntries.count) entries shown")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Load More") {
                viewModel.load(appending: true)
            }
            .disabled(viewModel.isLoading)
            .buttonStyle(.borderless)

            if viewModel.isLoading {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 16, height: 16)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
            Spacer()
            Button("Dismiss") {
                viewModel.loadError = nil
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            levelPicker
            categoryPicker
            searchField
            Divider()
            refreshButton
            copyButton
        }
    }

    private var levelPicker: some View {
        Picker("Level", selection: $viewModel.filterLevel) {
            Text("All Levels").tag(Optional<OSLogEntryLog.Level>.none)
            Divider()
            Text("Debug").tag(Optional<OSLogEntryLog.Level>.some(.debug))
            Text("Info").tag(Optional<OSLogEntryLog.Level>.some(.info))
            Text("Notice").tag(Optional<OSLogEntryLog.Level>.some(.notice))
            Text("Error").tag(Optional<OSLogEntryLog.Level>.some(.error))
            Text("Fault").tag(Optional<OSLogEntryLog.Level>.some(.fault))
        }
        .pickerStyle(.menu)
        .frame(width: 110)
        .help("Filter by log level")
    }

    private var categoryPicker: some View {
        Picker("Category", selection: $viewModel.filterCategory) {
            Text("All Categories").tag(Optional<String>.none)
            Divider()
            ForEach(LogViewerViewModel.knownCategories, id: \.self) { cat in
                Text(cat).tag(Optional<String>.some(cat))
            }
        }
        .pickerStyle(.menu)
        .frame(width: 130)
        .help("Filter by category")
    }

    private var searchField: some View {
        TextField("Search", text: $viewModel.searchText)
            .textFieldStyle(.roundedBorder)
            .frame(width: 160)
    }

    private var refreshButton: some View {
        Button {
            viewModel.load()
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(viewModel.isLoading)
        .help("Reload log entries")
    }

    private var copyButton: some View {
        Button {
            viewModel.copyToClipboard()
        } label: {
            Label("Copy Logs", systemImage: "doc.on.clipboard")
        }
        .help("Copy filtered entries to clipboard")
    }
}
