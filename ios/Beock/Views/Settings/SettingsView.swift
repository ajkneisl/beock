import BeockKit
import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Environment(HealthService.self) private var health
    @Environment(CalendarService.self) private var calendar

    @Query(sort: \PlanDay.order) private var days: [PlanDay]

    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var confirmRotate = false
    @State private var confirmServer = false
    @State private var signingOut = false
    /// Set when signing out would lose changes that couldn't be synced.
    @State private var unsynced: UnsyncedSignOut?

    private struct UnsyncedSignOut {
        var changes: UnsyncedChanges
        /// The server to switch to afterwards, when that is why we're signing out.
        var newServer: String?
    }
    @State private var copied = false
    @State private var serverDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    accountSection
                    connectionsSection
                    claudeSection
                    aiSection(settings: settings)
                    advancedSection(settings: settings)
                    signOutSection
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .disabled(signingOut)
            .alert("Not Synced", isPresented: Binding(get: { unsynced != nil }, set: { if !$0 { unsynced = nil } }),
                   presenting: unsynced) { pending in
                Button("Sign Out Anyway", role: .destructive) {
                    signOut(newServer: pending.newServer, losingChanges: true)
                }
                Button("Cancel", role: .cancel) { serverDraft = settings.serverURL }
            } message: { pending in
                Text(pending.changes.warning + (sync.lastError.map { " \($0)" } ?? ""))
            }
            .task {
                serverDraft = settings.serverURL
                health.updateConnection()
                await auth.refreshUser()
                if auth.mcpURL == nil { await auth.loadMCP() }
            }
        }
    }

    // MARK: Account

    private var accountSection: some View {
        Section("Account") {
            if let user = auth.user {
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.name?.isEmpty == false ? user.name! : (user.email ?? "Signed in"))
                        .font(.headline)
                    if user.name?.isEmpty == false, let email = user.email {
                        Text(email).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }

            Button {
                Task { await sync.syncNow(context: context, settings: settings) }
            } label: {
                HStack {
                    Text("Sync now")
                    Spacer()
                    if sync.isSyncing {
                        ProgressView()
                    } else if let lastSync = sync.lastSync {
                        Text(lastSync.formatted(.relative(presentation: .named)))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(sync.isSyncing)
            if let error = sync.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    /// Last on the page, away from everyday settings.
    private var signOutSection: some View {
        Section {
            Button {
                confirmSignOut = true
            } label: {
                HStack {
                    Text("Sign Out")
                    Spacer()
                    if signingOut { ProgressView() }
                }
            }
            .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { signOut() }
            } message: {
                Text("Data on this iPhone is removed. It stays in your account.")
            }

            Button("Delete Account", role: .destructive) { confirmDelete = true }
                .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete Account", role: .destructive) {
                        Task { _ = await auth.deleteAccount() }
                    }
                } message: {
                    Text("All your workouts and data are deleted. This can't be undone.")
                }
            if let error = auth.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private func signOut(newServer: String? = nil, losingChanges: Bool = false) {
        signingOut = true
        Task {
            if let changes = await auth.signOut(losingChanges: losingChanges) {
                unsynced = UnsyncedSignOut(changes: changes, newServer: newServer)
            } else if let newServer {
                settings.serverURL = newServer
            }
            signingOut = false
        }
    }

    // MARK: Claude (MCP)

    private var claudeSection: some View {
        Section {
            if let url = auth.mcpURL {
                Text(url)
                    .font(.footnote.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy Link") {
                    UIPasteboard.general.string = url
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
                Button("Rotate Link") { confirmRotate = true }
                    .confirmationDialog("Rotate the link?", isPresented: $confirmRotate, titleVisibility: .visible) {
                        Button("Rotate", role: .destructive) { Task { await auth.rotateMCP() } }
                    } message: {
                        Text("The old link stops working.")
                    }
            } else if auth.isLoadingMCP {
                HStack { Text("Loading"); Spacer(); ProgressView() }
            } else if auth.mcpLinkExistsElsewhere {
                Button("Create New Link") { confirmRotate = true }
                    .confirmationDialog("Create a new link?", isPresented: $confirmRotate, titleVisibility: .visible) {
                        Button("Create", role: .destructive) { Task { await auth.rotateMCP() } }
                    } message: {
                        Text("Your current link stops working.")
                    }
            } else {
                Button("Get Link") { Task { await auth.loadMCP() } }
            }
            if let error = auth.mcpError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Claude Connector")
        } footer: {
            Text("Add as a custom connector in Claude. Keep it private.")
        }
    }

    // MARK: Connections

    private var connectionsSection: some View {
        Section {
            healthRow
            if let error = health.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            calendarRow
            if let error = calendar.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Connections")
        } footer: {
            if health.isAvailable, health.connection == .denied {
                Text("To save workouts, allow Beock in the Health app under your profile, Apps.")
            }
        }
    }

    @ViewBuilder
    private var healthRow: some View {
        if !health.isAvailable {
            LabeledContent("Apple Health", value: "Not available")
        } else {
            switch health.connection {
            case .connected:
                LabeledContent("Apple Health") { connectedLabel }
            case .denied:
                LabeledContent("Apple Health", value: "No access")
            case .notConnected:
                Button {
                    Task {
                        await health.requestAuthorization()
                        await health.refresh(context: context)
                    }
                } label: {
                    HStack {
                        Text("Connect Apple Health")
                        Spacer()
                        if health.isRefreshing { ProgressView() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var calendarRow: some View {
        if calendar.hasAccess {
            LabeledContent("Calendar") { connectedLabel }
            Button("Update Calendar Events") {
                calendar.apply(days: days)
                try? context.save()
            }
            .disabled(!days.contains { $0.weekday != nil })
        } else {
            Button("Connect Calendar") {
                Task { await calendar.requestAccess() }
            }
        }
    }

    private var connectedLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
            Text("Connected")
        }
        .foregroundStyle(Theme.positive)
        .accessibilityElement(children: .combine)
    }

    // MARK: AI

    private func aiSection(settings: AppSettings) -> some View {
        @Bindable var settings = settings
        return Section {
            Picker("AI", selection: $settings.aiProvider) {
                ForEach(AIProvider.allCases) { Text($0.label).tag($0) }
            }
            switch settings.aiProvider {
            case .claude:
                SecureField("API key", text: $settings.claudeAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            case .apple:
                if AppleReviewProvider.availabilityDescription != nil {
                    Text("Not available on this device").font(.footnote).foregroundStyle(Theme.caution)
                }
            }
        } header: {
            Text("Review")
        } footer: {
            if settings.aiProvider == .claude {
                Text("Also writes the line at the top of Summary, whenever your training changes.")
            }
        }
    }

    // MARK: Advanced

    private func advancedSection(settings: AppSettings) -> some View {
        @Bindable var settings = settings
        return Section {
            DisclosureGroup("Advanced") {
                TextField(AppSettings.defaultServerURL, text: $serverDraft)
                    .font(.footnote.monospaced())
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if normalized(serverDraft) != normalized(settings.serverURL) {
                    Button("Switch Server") { confirmServer = true }
                        .confirmationDialog("Switch server?", isPresented: $confirmServer, titleVisibility: .visible) {
                            Button("Switch and Sign Out", role: .destructive) { switchServer() }
                            Button("Cancel", role: .cancel) { serverDraft = settings.serverURL }
                        } message: {
                            Text("You'll be signed out.")
                        }
                }
                if settings.aiProvider == .claude {
                    LabeledContent("Model") {
                        TextField("Model", text: $settings.claudeModel)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
            }
        }
    }

    private func normalized(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? AppSettings.defaultServerURL : trimmed
        return value.hasSuffix("/") ? String(value.dropLast()) : value
    }

    private func switchServer() {
        signOut(newServer: normalized(serverDraft))
    }
}
