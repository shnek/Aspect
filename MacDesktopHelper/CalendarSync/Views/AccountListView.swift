import SwiftUI
import SwiftData

// MARK: - AccountListView

/// Displays and manages the user's connected calendar accounts.
///
/// Accounts are read from SwiftData. OAuth flows are delegated to
/// `OAuthCoordinator`. Tokens are stored in the Keychain.
struct AccountListView: View {

    // MARK: - Environment

    @Environment(\.modelContext) private var modelContext

    // MARK: - SwiftData

    @Query(sort: \CalendarAccount.displayName) private var accounts: [CalendarAccount]

    // MARK: - State

    @State private var coordinator = OAuthCoordinator()
    @State private var isShowingAddSheet = false
    @State private var editingAccount: CalendarAccount?
    @State private var error: AccountListError?

    // MARK: - Body

    var body: some View {
        Group {
            if accounts.isEmpty {
                emptyState
            } else {
                accountList
            }
        }
        .navigationTitle("Calendar Accounts")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isShowingAddSheet = true
                } label: {
                    Label("Add Account", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isShowingAddSheet) {
            AddAccountSheet(coordinator: coordinator) { account in
                modelContext.insert(account)
            }
        }
        .sheet(item: $editingAccount) { account in
            EditAccountSheet(account: account)
        }
        .alert(item: $error) { err in
            Alert(
                title: Text("Account Error"),
                message: Text(err.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Calendar Accounts", systemImage: "calendar.badge.plus")
        } description: {
            Text("Connect a Google or Microsoft account to sync calendar events.")
        } actions: {
            Button("Add Account") {
                isShowingAddSheet = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Account List

    private var accountList: some View {
        List {
            ForEach(accounts) { account in
                AccountRow(
                    account: account,
                    onEdit: { editingAccount = account },
                    onDelete: { deleteAccount(account) }
                )
            }
        }
        .listStyle(.inset)
    }

    // MARK: - Actions

    private func deleteAccount(_ account: CalendarAccount) {
        // 1. Clean up all SyncedEventRecords that reference this account on either side.
        //    Two separate fetches are used because #Predicate does not reliably support
        //    OR across two different UUID properties.
        let accountID = account.id
        let originDescriptor = FetchDescriptor<SyncedEventRecord>(
            predicate: #Predicate { $0.originAccountID == accountID }
        )
        let targetDescriptor = FetchDescriptor<SyncedEventRecord>(
            predicate: #Predicate { $0.targetAccountID == accountID }
        )
        var recordsToDelete: [SyncedEventRecord] = []
        if let originRecords = try? modelContext.fetch(originDescriptor) {
            recordsToDelete.append(contentsOf: originRecords)
        }
        if let targetRecords = try? modelContext.fetch(targetDescriptor) {
            let existingIDs = Set(recordsToDelete.map(\.id))
            for record in targetRecords where !existingIDs.contains(record.id) {
                recordsToDelete.append(record)
            }
        }
        for record in recordsToDelete {
            modelContext.delete(record)
        }

        // 2. Remove OAuth tokens from the Keychain.
        do {
            try KeychainService.shared.deleteAllTokens(forAccount: account.id)
        } catch {
            self.error = AccountListError(
                message: "Could not remove tokens from Keychain: \(error.localizedDescription)"
            )
        }

        // 3. Delete the account itself.
        modelContext.delete(account)
        try? modelContext.save()
    }
}

// MARK: - AccountListError

private struct AccountListError: Identifiable {
    let id = UUID()
    let message: String
}

// MARK: - AccountRow

private struct AccountRow: View {

    @Bindable var account: CalendarAccount
    let onEdit: () -> Void
    let onDelete: () -> Void

    // MARK: - Body

    var body: some View {
        HStack(spacing: 12) {
            providerIcon
                .font(.title2)
                .frame(width: 36, height: 36)
                .background(iconBackground, in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName)
                    .fontWeight(.semibold)
                Text(account.emailAddress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                statusLabel
                    .font(.caption2)
            }

            Spacer()

            Toggle("Enabled", isOn: $account.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(account.isEnabled ? "Disable this account" : "Enable this account")
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Edit") { onEdit() }
            Divider()
            Button("Remove Account", role: .destructive) { onDelete() }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Remove", systemImage: "trash")
            }
            Button {
                onEdit()
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.accentColor)
        }
    }

    // MARK: - Subviews

    private var providerIcon: some View {
        Group {
            switch account.provider {
            case .google:
                Image(systemName: "g.circle.fill")
                    .foregroundStyle(.red)
            case .microsoft:
                Image(systemName: "square.grid.2x2.fill")
                    .foregroundStyle(.blue)
            }
        }
    }

    private var iconBackground: Color {
        switch account.provider {
        case .google: .red.opacity(0.1)
        case .microsoft: .blue.opacity(0.1)
        }
    }

    private var statusLabel: some View {
        Group {
            if let lastSync = account.lastSyncDate {
                Label(
                    "Synced \(lastSync.formatted(.relative(presentation: .named)))",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
            } else {
                Label("Never synced", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - AddAccountSheet

private struct AddAccountSheet: View {

    let coordinator: OAuthCoordinator
    let onSuccess: (CalendarAccount) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var isAuthenticating = false
    @State private var authError: String?

    // Calendar selection state — shown after OAuth succeeds.
    @State private var pendingTokens: OAuthTokens?
    @State private var pendingProvider: CalendarProvider?
    @State private var pendingEmail: String?
    @State private var calendars: [CalendarListEntry] = []
    @State private var selectedCalendarId: String = "primary"
    @State private var isLoadingCalendars = false

    private var isChoosingCalendar: Bool { pendingTokens != nil }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Group {
                if isChoosingCalendar {
                    calendarSelectionForm
                } else {
                    providerSelectionForm
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isChoosingCalendar ? "Select Calendar" : "Add Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if isChoosingCalendar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { finishAddAccount() }
                            .disabled(selectedCalendarId.isEmpty)
                    }
                }
            }
            .disabled(isAuthenticating || isLoadingCalendars)
            .overlay {
                if isAuthenticating {
                    ProgressView("Authenticating…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                if isLoadingCalendars {
                    ProgressView("Loading calendars…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .frame(minWidth: 380, minHeight: 300)
    }

    // MARK: - Provider Selection

    private var providerSelectionForm: some View {
        Form {
            Section("Choose a provider") {
                ForEach(CalendarProvider.allCases, id: \.self) { provider in
                    providerOption(provider)
                }
            }

            if let authError {
                Section {
                    Label(authError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
        }
    }

    // MARK: - Calendar Selection

    private var calendarSelectionForm: some View {
        Form {
            if let email = pendingEmail {
                Section {
                    LabeledContent("Account", value: email)
                }
            }

            Section("Select a calendar") {
                if calendars.isEmpty {
                    Text("No calendars found.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Calendar", selection: $selectedCalendarId) {
                        ForEach(calendars) { cal in
                            HStack {
                                Text(cal.summary)
                                if cal.isPrimary {
                                    Text("(Primary)")
                                        .foregroundStyle(.secondary)
                                        .font(.caption)
                                }
                            }
                            .tag(cal.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                }
            }
        }
    }

    // MARK: - Provider Row

    private func providerOption(_ provider: CalendarProvider) -> some View {
        Button {
            Task { await authenticate(with: provider) }
        } label: {
            HStack {
                providerIcon(for: provider)
                    .frame(width: 28)
                Text(provider.displayName)
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }

    private func providerIcon(for provider: CalendarProvider) -> some View {
        Group {
            switch provider {
            case .google:
                Image(systemName: "g.circle.fill")
                    .foregroundStyle(.red)
            case .microsoft:
                Image(systemName: "square.grid.2x2.fill")
                    .foregroundStyle(.blue)
            }
        }
        .font(.title3)
    }

    // MARK: - Authentication Flow

    @MainActor
    private func authenticate(with provider: CalendarProvider) async {
        authError = nil
        isAuthenticating = true
        defer { isAuthenticating = false }

        do {
            let tokens: OAuthTokens
            switch provider {
            case .google:
                tokens = try await coordinator.authenticateGoogle(
                    clientID: OAuthConfiguration.googleClientID,
                    clientSecret: OAuthConfiguration.googleClientSecret
                )
            case .microsoft:
                tokens = try await coordinator.authenticateMicrosoft(
                    clientID: OAuthConfiguration.microsoftClientID,
                    tenantID: OAuthConfiguration.microsoftTenantID,
                    clientSecret: OAuthConfiguration.microsoftClientSecret
                )
            }

            let email = await resolveEmail(
                provider: provider,
                accessToken: tokens.accessToken
            )

            pendingTokens = tokens
            pendingProvider = provider
            pendingEmail = email

            // Fetch calendar list for selection.
            await fetchCalendarList(provider: provider, accessToken: tokens.accessToken)
        } catch OAuthError.userCancelled {
            // User dismissed the browser — no error shown.
        } catch {
            authError = error.localizedDescription
        }
    }

    @MainActor
    private func fetchCalendarList(provider: CalendarProvider, accessToken: String) async {
        isLoadingCalendars = true
        defer { isLoadingCalendars = false }

        switch provider {
        case .google:
            let client = GoogleCalendarClient(
                oauthCoordinator: coordinator,
                oauthConfig: .fromStatic
            )
            if let list = try? await client.fetchCalendarList(accessToken: accessToken) {
                calendars = list
                // Pre-select the primary calendar.
                if let primary = list.first(where: \.isPrimary) {
                    selectedCalendarId = primary.id
                } else if let first = list.first {
                    selectedCalendarId = first.id
                }
            }
        case .microsoft:
            // Microsoft: default calendar for now.
            calendars = [CalendarListEntry(id: "default", summary: "Default Calendar", isPrimary: true)]
            selectedCalendarId = "default"
        }
    }

    private func finishAddAccount() {
        guard let tokens = pendingTokens,
              let provider = pendingProvider,
              let email = pendingEmail else { return }

        let calendarName = calendars.first(where: { $0.id == selectedCalendarId })?.summary ?? email

        let account = CalendarAccount(
            displayName: calendarName,
            emailAddress: email,
            provider: provider,
            calendarId: selectedCalendarId
        )

        do {
            try coordinator.storeTokens(tokens, forAccount: account.id)
            onSuccess(account)
            dismiss()
        } catch {
            authError = error.localizedDescription
        }
    }

    /// Fetches the signed-in user's email address from the provider's profile
    /// endpoint so we can populate `CalendarAccount.emailAddress`.
    private func resolveEmail(provider: CalendarProvider, accessToken: String) async -> String {
        switch provider {
        case .google:
            let url = URL(string: "https://www.googleapis.com/oauth2/v3/userinfo")!
            let req = NetworkService.authenticatedRequest(url: url, accessToken: accessToken)
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let email = json["email"] as? String
            else {
                return "Unknown"
            }
            return email

        case .microsoft:
            let url = URL(string: "https://graph.microsoft.com/v1.0/me?$select=mail,userPrincipalName")!
            let req = NetworkService.authenticatedRequest(url: url, accessToken: accessToken)
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let email = (json["mail"] as? String) ?? (json["userPrincipalName"] as? String)
            else {
                return "Unknown"
            }
            return email
        }
    }
}

// MARK: - EditAccountSheet

private struct EditAccountSheet: View {

    @Bindable var account: CalendarAccount
    @Environment(\.dismiss) private var dismiss

    @State private var draftName: String
    @State private var draftCalendarId: String

    init(account: CalendarAccount) {
        self.account = account
        self._draftName = State(initialValue: account.displayName)
        self._draftCalendarId = State(initialValue: account.calendarId)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Display Name") {
                    TextField("Name", text: $draftName)
                }
                Section("Calendar ID") {
                    TextField("Calendar ID", text: $draftCalendarId)
                        .font(.system(.body, design: .monospaced))
                    Text("Use \"primary\" for the main calendar, or paste a specific calendar ID.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Account Info") {
                    LabeledContent("Email", value: account.emailAddress)
                    LabeledContent("Provider", value: account.provider.displayName)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Edit Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        account.displayName = draftName
                        account.calendarId = draftCalendarId
                        dismiss()
                    }
                    .disabled(draftName.trimmingCharacters(in: .whitespaces).isEmpty
                              || draftCalendarId.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 320, minHeight: 250)
    }
}
