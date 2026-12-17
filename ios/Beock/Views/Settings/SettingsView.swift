import BeockKit
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Environment(HealthService.self) private var health
    @Environment(CalendarService.self) private var calendar
    @Environment(PhoneWatchBridge.self) private var watch

    @Query(sort: \PlanDay.order) private var days: [PlanDay]

    @State private var showFileImporter = false
    @State private var pendingImport: String?
    @State private var confirmImport = false
    @State private var importMessage: String?

    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var confirmRotate = false
    @State private var confirmServer = false
    @State private var signingOut = false
    @State private var copied = false
    @State private var serverDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                claudeSection
                healthSection
                aiSection(settings: settings)
                calendarSection
                watchSection
                dataSection
                advancedSection(settings: settings)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .disabled(signingOut)
            .task {
                serverDraft = settings.serverURL
                await auth.refreshUser()
                if auth.mcpURL == nil { await auth.loadMCP() }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText, .plainText]
            ) { result in
                switch result {
                case let .success(url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        requestImport(try String(contentsOf: url, encoding: .utf8))
                    } catch {
                        importMessage = "Couldn't read the file."
                    }
                case .failure:
                    importMessage = "Couldn't open the file."
                }
            }
            .confirmationDialog("Import into your plan?", isPresented: $confirmImport, titleVisibility: .visible) {
                Button("Import") {
                    if let markdown = pendingImport { runImport(markdown) }
                    pendingImport = nil
                }
                Button("Cancel", role: .cancel) { pendingImport = nil }
            } message: {
                Text("Adds days next to your current \(days.count).")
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

    private func signOut() {
        signingOut = true
        Task {
            await auth.signOut()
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

    // MARK: Health

    private var healthSection: some View {
        Section("Health") {
            if health.isAvailable {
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
            } else {
                Text("Not available on this device").foregroundStyle(.secondary)
            }
            if let error = health.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    // MARK: AI

    private func aiSection(settings: AppSettings) -> some View {
        @Bindable var settings = settings
        return Section("Review") {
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
                    Text("Not available on this device").font(.footnote).foregroundStyle(.orange)
                }
            }
        }
    }

    // MARK: Calendar

    private var calendarSection: some View {
        Section("Calendar") {
            if calendar.hasAccess {
                Button("Update Events") {
                    calendar.apply(days: days)
                    try? context.save()
                }
                .disabled(!days.contains { $0.weekday != nil })
            } else {
                Button("Allow Calendar") {
                    Task { await calendar.requestAccess() }
                }
            }
            if let error = calendar.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    // MARK: Watch

    private var watchSection: some View {
        Section("Apple Watch") {
            if watch.isPaired {
                Button("Send Plan to Watch") { watch.sendPlan(context: context) }
                if let received = watch.lastReceived {
                    LabeledContent("Last workout", value: received.formatted(.relative(presentation: .named)))
                }
            } else {
                Text("No watch paired").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Data

    private var dataSection: some View {
        Section("Data") {
            Button("Import Gym.md") { showFileImporter = true }
            if let importMessage {
                Text(importMessage).font(.footnote).foregroundStyle(.secondary)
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
        let target = normalized(serverDraft)
        signingOut = true
        Task {
            await auth.signOut()
            settings.serverURL = target
            signingOut = false
        }
    }

    // MARK: Import

    private func requestImport(_ markdown: String) {
        if days.isEmpty {
            runImport(markdown)
        } else {
            pendingImport = markdown
            confirmImport = true
        }
    }

    private func runImport(_ markdown: String) {
        let plan = GymNoteImporter.parse(markdown)
        guard !plan.days.isEmpty else {
            importMessage = "No plan days found."
            return
        }
        do {
            let summary = try GymNoteImporter.importPlan(plan, into: context)
            importMessage = "Imported \(summary.days) days, \(summary.sessions) sessions."
            watch.sendPlan(context: context)
            Task { await sync.syncNow(context: context, settings: settings) }
        } catch {
            importMessage = "Import failed."
        }
    }
}
