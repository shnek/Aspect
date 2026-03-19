import SwiftUI
import SwiftData

@main
struct AspectApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    // MARK: - SwiftData Model Container

    let modelContainer: ModelContainer

    // MARK: - Activity Coordinator

    /// Single coordinator instance that owns all activity-tracking components
    /// for the entire app lifetime.
    @State private var coordinator: ActivityCoordinator

    // MARK: - OAuth

    /// Shared coordinator that holds all cached OAuth tokens for the app lifetime.
    @State private var oauthCoordinator: OAuthCoordinator

    // MARK: - Sync

    /// Shared scheduler that drives the SyncEngine on a 15-minute timer and
    /// responds to manual "Sync Now" triggers from the menu bar.
    @State private var syncScheduler: SyncScheduler

    /// Whether the onboarding sheet is visible. Shown on first launch only.
    @State private var isShowingOnboarding: Bool =
        !UserDefaults.standard.bool(forKey: OnboardingView.hasCompletedOnboardingKey)

    // MARK: - Init

    init() {
        let schema = Schema([
            ActivitySession.self,
            LabelRule.self,
            DailySummary.self,
            CalendarAccount.self,
            SyncedEventRecord.self,
            SyncRule.self,
            SyncAuditEntry.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            let container = try ModelContainer(for: schema, configurations: config)
            modelContainer = container
            _coordinator = State(initialValue: ActivityCoordinator(modelContext: container.mainContext))

            // Build the sync stack. OAuthCoordinator is @MainActor; App.init()
            // runs on the main actor so this is safe.
            let sharedOAuthCoordinator = OAuthCoordinator()
            _oauthCoordinator = State(initialValue: sharedOAuthCoordinator)
            let googleClient = GoogleCalendarClient(oauthCoordinator: sharedOAuthCoordinator)
            let microsoftClient = MicrosoftGraphClient(oauthCoordinator: sharedOAuthCoordinator)
            let engine = SyncEngine(
                googleClient: googleClient,
                microsoftClient: microsoftClient,
                modelContainer: container
            )
            _syncScheduler = State(initialValue: SyncScheduler(syncEngine: engine))
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
    }

    // MARK: - Scene

    var body: some Scene {
        WindowGroup("Aspect", id: "main") {
            ContentView()
                .modelContainer(modelContainer)
                .environment(coordinator)
                .environment(syncScheduler)
                .environment(oauthCoordinator)
                .frame(minWidth: 900, minHeight: 600)
                .sheet(isPresented: $isShowingOnboarding) {
                    OnboardingView {
                        isShowingOnboarding = false
                    }
                }
                .task {
                    syncScheduler.startScheduler()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Aspect") {
                    NSApplication.shared.orderFrontStandardAboutPanel(nil)
                }
            }
        }

        MenuBarExtra("Aspect", systemImage: "rectangle.3.group.fill") {
            MenuBarView()
                .modelContainer(modelContainer)
                .environment(coordinator)
                .environment(syncScheduler)
                .environment(oauthCoordinator)
        }
        .menuBarExtraStyle(.menu)
    }
}

// MARK: - MenuBarView

struct MenuBarView: View {

    @Environment(ActivityCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow

    // MARK: - SwiftData: live today sessions

    @Query private var todaySessions: [ActivitySession]

    init() {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay

        // Fetch all sessions for today; idle filtering is done in computed
        // properties to avoid #Predicate limitations with Bool negation.
        _todaySessions = Query(
            filter: #Predicate<ActivitySession> { session in
                session.startTime >= startOfDay && session.startTime < endOfDay
            },
            sort: \.startTime
        )
    }

    // MARK: - Computed

    private var activeSessions: [ActivitySession] {
        todaySessions.filter { !$0.isIdle }
    }

    private var totalActiveSeconds: Double {
        activeSessions.reduce(0) { $0 + $1.effectiveDuration }
    }

    /// Top 3 labels by total time, sorted descending.
    private var topLabels: [(label: String, seconds: Double)] {
        let grouped = Dictionary(grouping: activeSessions, by: \.label)
        let totals = grouped.mapValues { sessions in
            sessions.reduce(0) { $0 + $1.effectiveDuration }
        }
        return totals
            .map { (label: $0.key, seconds: $0.value) }
            .sorted { $0.seconds > $1.seconds }
            .prefix(3)
            .map { $0 }
    }

    private var trackingBinding: Binding<Bool> {
        Binding(
            get: { coordinator.isTracking },
            set: { newValue in
                if newValue {
                    coordinator.startTracking()
                } else {
                    coordinator.stopTracking()
                }
            }
        )
    }

    // MARK: - Body

    var body: some View {
        // Today's summary — plain Text rows are rendered as non-interactive
        // items in .menu style MenuBarExtra.
        Text(todayDateString)
            .font(.caption)
            .foregroundStyle(.secondary)

        if activeSessions.isEmpty {
            Text("No activity tracked yet")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("Total: \(menuBarFormatDuration(totalActiveSeconds))")
                .font(.headline)

            ForEach(topLabels, id: \.label) { entry in
                Text("\(entry.label): \(menuBarFormatDuration(entry.seconds))")
                    .font(.caption)
            }
        }

        Divider()

        Toggle(coordinator.isTracking ? "Stop Tracking" : "Start Tracking",
               isOn: trackingBinding)

        Divider()

        Button {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        } label: {
            Label("Open Dashboard", systemImage: "rectangle.3.group.fill")
        }
        .keyboardShortcut("d", modifiers: [.command, .shift])

        Button {
            Task {
                await triggerSync()
            }
        } label: {
            Label("Sync Now", systemImage: "arrow.clockwise")
        }
        .keyboardShortcut("s", modifiers: [.command, .shift])

        Divider()

        Button("Quit Aspect", role: .destructive) {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    // MARK: - Helpers

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMMM d"
        return f
    }()

    private var todayDateString: String {
        Self.dateFormatter.string(from: Date())
    }

    // MARK: - Actions

    private func triggerSync() async {
        // Will be wired to the sync service once implemented by the services agent.
        // For now, post a notification that the sync service will observe.
        NotificationCenter.default.post(name: .syncNowRequested, object: nil)
    }
}

// MARK: - Duration Formatting (menu bar)

/// Compact duration formatter used in the menu bar summary.
private func menuBarFormatDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    if hours > 0 {
        return "\(hours)h \(minutes)m"
    } else if minutes > 0 {
        return "\(minutes)m"
    } else {
        return "\(total % 60)s"
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let syncNowRequested = Notification.Name("com.aspect.app.syncNowRequested")
}
