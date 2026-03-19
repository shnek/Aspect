import SwiftUI
import SwiftData

// MARK: - CalendarEventListViewModel

/// Drives `CalendarEventListView`. Handles account selection, fetching via
/// the appropriate API client, and groups events by calendar day.
@MainActor
@Observable
final class CalendarEventListViewModel {

    // MARK: - Published State

    var selectedAccount: CalendarAccount?
    var groupedEvents: [(day: Date, events: [CalendarEvent])] = []
    var isLoading = false
    var errorMessage: String?

    // MARK: - Dependencies

    private let oauthCoordinator: OAuthCoordinator
    private let config: OAuthConfig

    // MARK: - Clients (one per provider, eagerly initialised)

    @ObservationIgnored private let googleClient: GoogleCalendarClient
    @ObservationIgnored private let microsoftClient: MicrosoftGraphClient

    // MARK: - Init

    init(oauthCoordinator: OAuthCoordinator, config: OAuthConfig = .fromStatic) {
        self.oauthCoordinator = oauthCoordinator
        self.config = config
        self.googleClient = GoogleCalendarClient(
            oauthCoordinator: oauthCoordinator,
            oauthConfig: config
        )
        self.microsoftClient = MicrosoftGraphClient(
            oauthCoordinator: oauthCoordinator,
            oauthConfig: config
        )
    }

    // MARK: - Actions

    func fetchEvents() async {
        guard let account = selectedAccount else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let snapshot = AccountSnapshot(
                id: account.id,
                provider: account.provider,
                syncToken: nil,  // Always full fetch for display
                displayName: account.displayName,
                emailAddress: account.emailAddress,
                calendarId: account.calendarId
            )
            let result: CalendarFetchResult
            switch account.provider {
            case .google:
                result = try await googleClient.fetchEvents(snapshot: snapshot)
            case .microsoft:
                result = try await microsoftClient.fetchEvents(snapshot: snapshot)
            }
            groupedEvents = group(events: result.events)
        } catch {
            errorMessage = error.localizedDescription
            groupedEvents = []
        }
    }

    func selectAccount(_ account: CalendarAccount) {
        selectedAccount = account
        groupedEvents = []
        errorMessage = nil
    }

    // MARK: - Private Helpers

    /// Groups events by calendar day (midnight UTC), sorted ascending,
    /// excluding cancelled events.
    private func group(events: [CalendarEvent]) -> [(day: Date, events: [CalendarEvent])] {
        let calendar = Calendar(identifier: .gregorian)
        let active = events.filter { $0.status != .cancelled }
            .sorted { $0.startDate < $1.startDate }

        var buckets: [Date: [CalendarEvent]] = [:]
        for event in active {
            let day = calendar.startOfDay(for: event.startDate)
            buckets[day, default: []].append(event)
        }
        return buckets.keys.sorted().map { day in
            (day: day, events: buckets[day] ?? [])
        }
    }
}

// MARK: - CalendarEventListView

/// Read-only event list that lets the user verify their calendar data
/// is accessible before enabling sync rules.
struct CalendarEventListView: View {

    // MARK: - Environment

    @Environment(\.modelContext) private var modelContext
    @Environment(OAuthCoordinator.self) private var oauthCoordinator

    // MARK: - SwiftData

    @Query(sort: \CalendarAccount.displayName) private var accounts: [CalendarAccount]

    // MARK: - State

    @State private var viewModel: CalendarEventListViewModel?

    // MARK: - Body

    var body: some View {
        Group {
            if accounts.isEmpty {
                emptyAccountState
            } else {
                mainContent
            }
        }
        .navigationTitle("Calendar Events")
        .onAppear { setupViewModel() }
    }

    // MARK: - Main Content

    private var mainContent: some View {
        VStack(spacing: 0) {
            accountPicker
                .padding([.horizontal, .top])

            Divider()
                .padding(.top, 8)

            if let vm = viewModel {
                eventContent(vm: vm)
            }
        }
    }

    // MARK: - Account Picker

    private var accountPicker: some View {
        HStack {
            Text("Account:")
                .foregroundStyle(.secondary)

            Picker("Account", selection: Binding(
                get: { viewModel?.selectedAccount },
                set: { account in
                    if let account {
                        viewModel?.selectAccount(account)
                        Task { await viewModel?.fetchEvents() }
                    }
                }
            )) {
                Text("Select an account").tag(Optional<CalendarAccount>.none)
                ForEach(accounts) { account in
                    HStack {
                        providerIcon(for: account.provider)
                        Text(account.displayName)
                    }
                    .tag(Optional(account))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 280)

            Spacer()

            refreshButton
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await viewModel?.fetchEvents() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(viewModel?.selectedAccount == nil || viewModel?.isLoading == true)
        .help("Re-fetch events from the selected account")
    }

    // MARK: - Event Content

    @ViewBuilder
    private func eventContent(vm: CalendarEventListViewModel) -> some View {
        if vm.isLoading {
            loadingView
        } else if let error = vm.errorMessage {
            errorView(message: error)
        } else if vm.selectedAccount == nil {
            placeholderView
        } else if vm.groupedEvents.isEmpty {
            noEventsView
        } else {
            eventList(vm: vm)
        }
    }

    // MARK: - Event List

    private func eventList(vm: CalendarEventListViewModel) -> some View {
        List {
            ForEach(vm.groupedEvents, id: \.day) { group in
                Section(header: dayHeader(group.day)) {
                    ForEach(group.events, id: \.id) { event in
                        EventRow(event: event)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    // MARK: - State Views

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("Fetching events…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(message: String) -> some View {
        ContentUnavailableView {
            Label("Fetch Failed", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .multilineTextAlignment(.center)
        } actions: {
            Button("Try Again") {
                Task { await viewModel?.fetchEvents() }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholderView: some View {
        ContentUnavailableView(
            "Select an Account",
            systemImage: "calendar",
            description: Text("Choose a connected account above to view its events.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noEventsView: some View {
        ContentUnavailableView(
            "No Events",
            systemImage: "calendar.badge.exclamationmark",
            description: Text("No events were found in the ±30/+60 day window.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyAccountState: some View {
        ContentUnavailableView {
            Label("No Calendar Accounts", systemImage: "calendar.badge.plus")
        } description: {
            Text("Add a Google or Microsoft account in the Accounts tab first.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Private Helpers

    private func dayHeader(_ date: Date) -> some View {
        Text(date, format: .dateTime.weekday(.wide).month(.wide).day())
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
    }

    private func providerIcon(for provider: CalendarProvider) -> some View {
        Group {
            switch provider {
            case .google:
                Image(systemName: "g.circle.fill").foregroundStyle(.red)
            case .microsoft:
                Image(systemName: "square.grid.2x2.fill").foregroundStyle(.blue)
            }
        }
        .font(.caption)
    }

    private func setupViewModel() {
        guard viewModel == nil else { return }
        viewModel = CalendarEventListViewModel(oauthCoordinator: oauthCoordinator)
        // Pre-select the first account for convenience.
        if let first = accounts.first {
            viewModel?.selectAccount(first)
            Task { await viewModel?.fetchEvents() }
        }
    }
}

// MARK: - EventRow

private struct EventRow: View {

    let event: CalendarEvent

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Time column
            VStack(alignment: .trailing, spacing: 2) {
                if event.isAllDay {
                    Text("All Day")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(event.startDate, format: .dateTime.hour().minute())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(event.endDate, format: .dateTime.hour().minute())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 52, alignment: .trailing)

            // Colour accent strip
            RoundedRectangle(cornerRadius: 2)
                .fill(statusColor(for: event.status))
                .frame(width: 3)
                .padding(.vertical, 2)

            // Details column
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(event.summary)
                        .font(.body)
                        .lineLimit(1)

                    statusBadge(for: event.status)
                }

                if let location = event.location {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let organizer = event.organizer {
                    Label(organizer, systemImage: "person")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Helpers

    @ViewBuilder
    private func statusBadge(for status: EventStatus) -> some View {
        switch status {
        case .confirmed:
            EmptyView()
        case .tentative:
            Text("Tentative")
                .font(.caption2)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.orange.opacity(0.15), in: Capsule())
                .foregroundStyle(.orange)
        case .cancelled:
            Text("Cancelled")
                .font(.caption2)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.red.opacity(0.12), in: Capsule())
                .foregroundStyle(.red)
        }
    }

    private func statusColor(for status: EventStatus) -> Color {
        switch status {
        case .confirmed: .accentColor
        case .tentative: .orange
        case .cancelled: .red
        }
    }

    private var accessibilityLabel: String {
        var parts: [String] = [event.summary]
        if event.isAllDay {
            parts.append("All day")
        } else {
            parts.append(event.startDate.formatted(date: .omitted, time: .shortened))
            parts.append("to")
            parts.append(event.endDate.formatted(date: .omitted, time: .shortened))
        }
        if event.status == .tentative { parts.append("Tentative") }
        if event.status == .cancelled { parts.append("Cancelled") }
        return parts.joined(separator: ", ")
    }
}
