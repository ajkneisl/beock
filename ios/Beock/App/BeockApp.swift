import BeockKit
import SwiftData
import SwiftUI

@main
struct BeockApp: App {
    let container: ModelContainer
    @State private var settings: AppSettings
    @State private var auth: AuthService
    @State private var appState = AppState()
    @State private var health = HealthService()
    @State private var sync: SyncService
    @State private var reviews = ReviewService()
    @State private var pulses = PulseService()
    @State private var calendar = CalendarService()
    @State private var watch: PhoneWatchBridge
    @State private var restTimer = RestTimer()

    init() {
        do {
            container = try BeockSchema.makeContainer()
        } catch {
            fatalError("Could not open the Beock store: \(error)")
        }
        let settings = AppSettings()
        let sync = SyncService()
        _settings = State(initialValue: settings)
        _sync = State(initialValue: sync)
        _auth = State(initialValue: AuthService(settings: settings, container: container, sync: sync))
        _watch = State(initialValue: PhoneWatchBridge(container: container))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isSignedIn {
                    RootView()
                } else {
                    LoginView()
                }
            }
            .environment(settings)
            .environment(auth)
            .environment(appState)
            .environment(health)
            .environment(sync)
            .environment(reviews)
            .environment(pulses)
            .environment(calendar)
            .environment(watch)
            .environment(restTimer)
            .onChange(of: auth.isSignedIn) { _, signedIn in
                // Drop in-memory state that belonged to the previous account.
                guard !signedIn else { return }
                appState = AppState()
                reviews = ReviewService()
                pulses = PulseService()
            }
            .task { await auth.refreshUser() }
        }
        .modelContainer(container)
    }
}

/// Cross-screen UI state: the session being logged.
@Observable
final class AppState {
    var activeSession: WorkoutSession?
    /// Called with each workout closed here without the user (idle), so the watch closes it too.
    @ObservationIgnored var onClosed: ((WatchLiveSession) -> Void)?
    var selectedTab: Tab = .summary

    enum Tab: Hashable { case summary, train, history }

    /// Resume an unfinished session, or start a new one for `day`.
    func start(day: PlanDay, context: ModelContext) {
        if let active = activeSession, active.isActive {
            return
        }
        // A minimized session is still open in the store: resume it instead of starting a second one.
        resumeIfNeeded(context: context)
        if activeSession != nil { return }
        let session = WorkoutSession(day: day)
        context.insert(session)
        try? context.save()
        activeSession = session
    }

    /// Brings back the open workout, after closing any that were abandoned (nothing logged for
    /// an hour), so a forgotten session never comes back as live hours later.
    func resumeIfNeeded(context: ModelContext) {
        closeAbandoned(context: context)
        guard activeSession == nil else { return }
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        activeSession = try? context.fetch(descriptor).first
    }

    /// Ends abandoned sessions at their last set, keeping the sets. One without sets is deleted.
    /// They are never written to Health, which only happens when the user finishes a workout.
    private func closeAbandoned(context: ModelContext) {
        let open = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.endedAt == nil }))) ?? []
        // The watch decides for a workout it is recording: the phone may simply not have its
        // latest sets yet, and closing it here would end a workout still going on the wrist.
        let onWatch = RecentSessionIDs(key: RecentSessionIDs.trackedOnWatch)
        var changed = false
        for session in open {
            let setTimes = session.sets.map(\.completedAt)
            guard HealthWorkoutPolicy.isAbandoned(startedAt: session.startedAt, setTimes: setTimes) else { continue }
            // Backstop when the watch never reports again: close it anyway after four hours idle.
            let idle = Date.now.timeIntervalSince(HealthWorkoutPolicy.lastActivity(startedAt: session.startedAt, setTimes: setTimes))
            if onWatch.contains(session.id), idle < HealthWorkoutPolicy.maxDuration { continue }
            // Not finished by the user: the watch is told, and neither device writes it to Health.
            RecentSessionIDs(key: RecentSessionIDs.abandoned).insert(session.id)
            if setTimes.isEmpty {
                if var gone = WatchLiveSession(session: session) {
                    gone.discarded = true
                    onClosed?(gone)
                }
                if activeSession?.id == session.id { activeSession = nil }
                context.deleteSynced(session)
            } else {
                // If it's on screen, SessionView sees endedAt and shows the summary.
                session.endedAt = HealthWorkoutPolicy.lastActivity(startedAt: session.startedAt, setTimes: setTimes)
                session.touch()
                if let ended = WatchLiveSession(session: session) { onClosed?(ended) }
            }
            changed = true
        }
        if changed { try? context.save() }
    }

    /// beock://session (Live Activity) reopens the open workout; beock://start?day=<uuid>
    /// (calendar events) starts one.
    func handle(url: URL, context: ModelContext) {
        if url.scheme == "beock", url.host() == "session" {
            resumeIfNeeded(context: context)
            return
        }
        guard url.scheme == "beock", url.host() == "start",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "day" })?.value
                .flatMap(UUID.init(uuidString:))
        else { return }
        let predicate = #Predicate<PlanDay> { $0.id == id }
        if let day = try? context.fetch(FetchDescriptor(predicate: predicate)).first {
            start(day: day, context: context)
        }
    }
}
