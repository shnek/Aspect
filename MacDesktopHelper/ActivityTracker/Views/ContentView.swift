import SwiftUI

// MARK: - SidebarItem

/// Represents each navigable destination in the sidebar.
enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard      = "Dashboard"
    case labels         = "Labels"
    case summary        = "Summary"
    case accounts       = "Accounts"
    case calendarEvents = "Calendar Events"
    case syncStatus     = "Sync Status"
    case syncRules      = "Sync Rules"
    case logs           = "Logs"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard:      return "person.text.rectangle.fill"
        case .labels:         return "tag.fill"
        case .summary:        return "chart.bar.fill"
        case .accounts:       return "calendar.badge.checkmark"
        case .calendarEvents: return "calendar.day.timeline.left"
        case .syncStatus:     return "arrow.triangle.2.circlepath"
        case .syncRules:      return "arrow.triangle.branch"
        case .logs:           return "doc.plaintext"
        }
    }

    // MARK: Section grouping

    static let activityItems:  [SidebarItem] = [.dashboard, .labels, .summary]
    static let calendarItems:  [SidebarItem] = [.accounts, .calendarEvents]
    static let syncItems:      [SidebarItem] = [.syncStatus, .syncRules]
    static let logsItems:      [SidebarItem] = [.logs]
}

// MARK: - ContentView

/// Root view displayed by the main WindowGroup.
/// Uses a NavigationSplitView with a grouped sidebar inspired by macOS Calendar and Mail.
struct ContentView: View {

    @State private var selection: SidebarItem? = .dashboard
    @State private var permissionsManager = PermissionsManager()

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailView
                .safeAreaInset(edge: .top) {
                    if !permissionsManager.allPermissionsGranted {
                        permissionsBanner
                    }
                }
        }
        .frame(minWidth: 900, minHeight: 600)
        .onAppear { permissionsManager.startMonitoring() }
        .onDisappear { permissionsManager.stopMonitoring() }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Activity") {
                ForEach(SidebarItem.activityItems) { item in
                    sidebarRow(item)
                }
            }

            Section("Calendar") {
                ForEach(SidebarItem.calendarItems) { item in
                    sidebarRow(item)
                }
            }

            Section("Sync") {
                ForEach(SidebarItem.syncItems) { item in
                    sidebarRow(item)
                }
            }

            Section("Logs") {
                ForEach(SidebarItem.logsItems) { item in
                    sidebarRow(item)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Aspect")
    }

    private func sidebarRow(_ item: SidebarItem) -> some View {
        Label(item.rawValue, systemImage: item.icon)
            .tag(item)
    }

    // MARK: Detail

    @ViewBuilder
    private var detailView: some View {
        switch selection {
        case .dashboard, .none:
            NavigationStack { ActivityDashboardView() }
        case .labels:
            NavigationStack { LabelConfigView() }
        case .summary:
            NavigationStack { DailySummaryView() }
        case .accounts:
            NavigationStack { AccountListView() }
        case .calendarEvents:
            NavigationStack { CalendarEventListView() }
        case .syncStatus:
            NavigationStack { SyncStatusView() }
        case .syncRules:
            NavigationStack { SyncRulesView() }
        case .logs:
            NavigationStack { LogViewerView() }
        }
    }

    // MARK: Permissions Banner

    private var permissionsBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Missing Permissions")
                    .fontWeight(.semibold)
                Text("Window titles require Accessibility and Screen Recording permissions. You may need to restart the app after granting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !permissionsManager.accessibilityGranted {
                Button("Grant Accessibility") {
                    permissionsManager.requestAccessibility()
                }
                .buttonStyle(.bordered)
            }
            if !permissionsManager.screenRecordingGranted {
                Button("Grant Screen Recording") {
                    permissionsManager.requestScreenRecording()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal)
        .padding(.top, 8)
    }
}
