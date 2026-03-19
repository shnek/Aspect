import SwiftUI
import SwiftData
import AppKit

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

// MARK: - App Icon Helper

@MainActor
private func appIcon(for bundleID: String) -> NSImage {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    return NSWorkspace.shared.icon(forFile: "/Applications")
}

// MARK: - Label Color

private func labelColor(for label: String) -> Color {
    let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .red, .yellow]
    let index = abs(label.hashValue) % palette.count
    return palette[index]
}

// MARK: - ActivityDashboardView

struct ActivityDashboardView: View {

    // MARK: - Environment

    @Environment(ActivityCoordinator.self) private var coordinator

    // MARK: - SwiftData

    @Query private var todaySessions: [ActivitySession]

    // MARK: - Init

    init() {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay

        _todaySessions = Query(
            filter: #Predicate<ActivitySession> { session in
                session.startTime >= startOfDay && session.startTime < endOfDay
            },
            sort: \.startTime,
            order: .reverse
        )
    }

    // MARK: - Computed

    private var nonIdleSessions: [ActivitySession] {
        todaySessions.filter { !$0.isIdle }
    }

    private var totalTrackedSeconds: Double {
        nonIdleSessions.reduce(0) { $0 + $1.effectiveDuration }
    }

    private var groupedSessions: [(label: String, sessions: [ActivitySession])] {
        let grouped = Dictionary(grouping: nonIdleSessions, by: \.label)
        return grouped
            .map { (label: $0.key, sessions: $0.value) }
            .sorted { $0.label < $1.label }
    }

    // MARK: - Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                totalTimeHeader
                if coordinator.isTracking {
                    activeSessionCard
                }
                sessionsList
            }
            .padding()
        }
        .navigationTitle("Dashboard")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    toggleTracking()
                } label: {
                    Label(
                        coordinator.isTracking ? "Stop Tracking" : "Start Tracking",
                        systemImage: coordinator.isTracking ? "stop.circle.fill" : "play.circle.fill"
                    )
                }
                .tint(coordinator.isTracking ? .red : .green)
            }
        }
    }

    // MARK: - Subviews

    private var totalTimeHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Today's Tracked Time")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text(formatDuration(totalTrackedSeconds))
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(nonIdleSessions.count) sessions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Circle()
                    .fill(coordinator.isTracking ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 10, height: 10)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var activeSessionCard: some View {
        Group {
            if let currentApp = coordinator.windowObserver.currentApp {
                TimelineView(.periodic(from: Date(), by: 1)) { _ in
                    ActiveSessionCardContent(appInfo: currentApp)
                }
            } else {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for active window…")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var sessionsList: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Today's Sessions")
                .font(.title3)
                .fontWeight(.semibold)

            if groupedSessions.isEmpty {
                ContentUnavailableView(
                    "No Sessions Yet",
                    systemImage: "clock",
                    description: Text("Start tracking to record activity sessions.")
                )
            } else {
                ForEach(groupedSessions, id: \.label) { group in
                    SessionGroupSection(label: group.label, sessions: group.sessions)
                }
            }
        }
    }

    // MARK: - Actions

    private func toggleTracking() {
        if coordinator.isTracking {
            coordinator.stopTracking()
        } else {
            coordinator.startTracking()
        }
    }
}

// MARK: - ActiveSessionCardContent

private struct ActiveSessionCardContent: View {

    let appInfo: WindowObserver.AppInfo

    /// Marks when this app became frontmost. Reset in `onAppear` each time a
    /// new app becomes active (parent rebuilds the card with a new `appInfo`).
    @State private var sessionStart: Date = Date()

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: appIcon(for: appInfo.bundleID))
                .resizable()
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(appInfo.appName)
                        .font(.headline)
                    Spacer()
                    Text(formatDuration(Date().timeIntervalSince(sessionStart)))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if !appInfo.windowTitle.isEmpty {
                    Text(appInfo.windowTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            LabelBadge(label: "Active")
        }
        .padding()
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.green.opacity(0.3), lineWidth: 1)
        )
        .onAppear { sessionStart = Date() }
    }
}

// MARK: - SessionGroupSection

private struct SessionGroupSection: View {

    let label: String
    let sessions: [ActivitySession]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                LabelBadge(label: label)
                Text("\(sessions.count) session\(sessions.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatDuration(sessions.reduce(0) { $0 + $1.effectiveDuration }))
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 4) {
                ForEach(sessions) { session in
                    SessionRowView(session: session)
                }
            }
        }
    }
}

// MARK: - SessionRowView

private struct SessionRowView: View {

    let session: ActivitySession

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: appIcon(for: session.appBundleID))
                .resizable()
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.appName)
                    .font(.subheadline)
                    .fontWeight(.medium)
                if !session.windowTitle.isEmpty {
                    Text(session.windowTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer()

            Text(formatDuration(session.effectiveDuration))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - LabelBadge

struct LabelBadge: View {

    let label: String

    var body: some View {
        Text(label)
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(labelColor(for: label), in: Capsule())
    }
}
