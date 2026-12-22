import BeockKit
import Foundation
import HealthKit
import SwiftData
import WatchConnectivity

/// Sends the plan (with prefilled weights) to the watch and keeps the open workout in step with it:
/// a workout started on either device opens on the other, and sets, rest, pause, finish and
/// discard are mirrored both ways.
///
/// Health: a workout is written once, and only when the user finishes it on either device. The
/// watch writes it when it was recording it (with heart rate); otherwise the phone does. Discarded
/// workouts and ones closed for being idle are never written.
@Observable
final class PhoneWatchBridge: NSObject, WCSessionDelegate {
    private let container: ModelContainer
    /// Bumped when the watch changes the sets of the open workout, so SessionView can follow.
    private(set) var remoteSetsRevision = 0

    /// Set by RootView: where a workout started on the watch is opened, and who writes to Health.
    @ObservationIgnored weak var appState: AppState?
    @ObservationIgnored weak var restTimer: RestTimer?
    @ObservationIgnored weak var health: HealthService?

    /// Latest state per session, sent or received, to drop echoes and out-of-order copies.
    @ObservationIgnored private var lastState: [UUID: WatchLiveSession] = [:]
    @ObservationIgnored private var launchedWatchApp: Set<UUID> = []
    /// Kept on disk, so a relaunch can't make both devices (or neither) write a workout.
    @ObservationIgnored private let trackedOnWatch = RecentSessionIDs(key: RecentSessionIDs.trackedOnWatch)
    /// Workouts recorded by a watch that can't save an effort rating (before watchOS 11).
    @ObservationIgnored private let effortUnsupported = RecentSessionIDs(key: RecentSessionIDs.effortUnsupported)
    @ObservationIgnored private let writtenToHealth = RecentSessionIDs(key: RecentSessionIDs.writtenToHealth)
    @ObservationIgnored private let abandoned = RecentSessionIDs(key: RecentSessionIDs.abandoned)
    @ObservationIgnored private let closed = RecentSessionIDs(key: RecentSessionIDs.closed)
    /// Workouts this phone wrote to Health, and effort ratings waiting for their workout.
    @ObservationIgnored private var written: [UUID: HKWorkout] = [:]
    @ObservationIgnored private var pendingEffort: [UUID: Int] = [:]
    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var planUpdates: Task<Void, Never>?
    /// The plan the watch was last given, so saves that don't change it send nothing.
    @ObservationIgnored private var sentDays: [WatchDay]?

    init(container: ModelContainer) {
        self.container = container
        super.init()
        guard WCSession.isSupported() else { return }
        keepPlanInSync()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private var canReachWatch: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }

    /// Sends the plan after every saved change to it, wherever it was made. Waits a moment so a
    /// burst of saves is sent once. Not while a workout is on screen: each logged set would change
    /// the suggested weights, and finishing sends the plan anyway.
    private func keepPlanInSync() {
        planUpdates = Task { [weak self, container] in
            let saves = NotificationCenter.default.notifications(named: ModelContext.didSave)
                .map { _ in () }
            var pending: Task<Void, Never>?
            for await _ in saves {
                pending?.cancel()
                pending = Task {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self, self.appState?.activeSession?.isActive != true else { return }
                    self.sendPlan(context: container.mainContext)
                }
            }
        }
    }

    func sendPlan(context: ModelContext) {
        guard canReachWatch, let days = try? context.fetch(FetchDescriptor<PlanDay>()) else { return }
        let plan = WatchPlan(days: days)
        guard plan.days != sentDays, let data = try? JSONEncoder().encode(plan) else { return }
        // The application context is one dictionary: keep the live workout next to the plan.
        var payload = WCSession.default.applicationContext
        payload[WatchKeys.plan] = data
        do {
            try WCSession.default.updateApplicationContext(payload)
            sentDays = plan.days
        } catch {
            // Left unsent, so the next save or opening the app tries again.
        }
    }

    /// Puts the last known rest and pause of this workout into the rest timer, for a SessionView
    /// opened after the watch's update arrived.
    func restoreTimer(for id: UUID) {
        guard let state = lastState[id], state.isOpen else { return }
        restTimer?.sync(workout: id, restStartedAt: state.restStartedAt, restEndsAt: state.restEndsAt,
                        pausedAt: state.pausedAt, pausedTotal: state.pausedTotal)
    }

    /// Whether the watch is recording this workout to Health (then it writes it, not the phone).
    func isTrackedOnWatch(_ id: UUID) -> Bool { trackedOnWatch.contains(id) }

    /// Whether an effort rating for this workout can be saved. Not when the watch writes the
    /// workout and is too old to save one with it.
    func canRateEffort(_ id: UUID) -> Bool {
        !(trackedOnWatch.contains(id) && effortUnsupported.contains(id))
    }

    /// The user finished this workout (here, or on a watch that wasn't recording it): write it to
    /// Health from the phone, unless the watch is recording it or it was written already.
    func recordFinishedWorkout(id: UUID, startedAt: Date, endedAt: Date, setTimes: [Date]) {
        guard !trackedOnWatch.contains(id), !abandoned.contains(id), !writtenToHealth.contains(id),
              let health else { return }
        writtenToHealth.insert(id)
        Task {
            guard let workout = await health.saveWorkout(startedAt: startedAt, endedAt: endedAt, setTimes: setTimes)
            else { return }
            written[id] = workout
            if let score = pendingEffort.removeValue(forKey: id) { await health.saveEffort(score, for: workout) }
        }
    }

    /// The user rated a workout they finished here: attach it to the Health workout, here when
    /// the phone writes it, or on the watch when the watch is recording it.
    func recordEffort(sessionID id: UUID, score: Int) {
        if trackedOnWatch.contains(id) {
            guard WCSession.isSupported(), WCSession.default.activationState == .activated,
                  let data = try? JSONEncoder().encode(WorkoutEffort(sessionID: id, score: score)) else { return }
            // Queued, so it arrives even if the watch is out of reach right now.
            WCSession.default.transferUserInfo([WatchKeys.effort: data])
        } else {
            attachEffort(sessionID: id, score: score)
        }
    }

    /// Attaches to the workout this phone wrote, now or once it has been written.
    private func attachEffort(sessionID id: UUID, score: Int) {
        if let workout = written[id], let health {
            Task { await health.saveEffort(score, for: workout) }
        } else {
            pendingEffort[id] = score
        }
    }

    /// Fills in what the phone's own copy of a workout doesn't hold, so it matches the watch's.
    private func addWatchFlags(to state: inout WatchLiveSession) {
        state.trackedOnWatch = trackedOnWatch.contains(state.id)
        state.effortUnsupported = effortUnsupported.contains(state.id) ? true : nil
        if state.endedAt != nil, abandoned.contains(state.id) { state.abandoned = true }
    }

    /// Sends the phone's copy of the open workout, unless it is what the watch just sent.
    func sendLive(_ state: WatchLiveSession) {
        var state = state
        addWatchFlags(to: &state)
        if let last = lastState[state.id], last.sameState(as: state) { return }
        if state.isOpen && closed.contains(state.id) { return }
        state.stamp(after: lastState[state.id])
        lastState[state.id] = state
        if !state.isOpen { closed.insert(state.id) }
        transmit(state)

        // Started here: bring the watch app up so it can follow (and record heart rate).
        if state.isOpen, !state.trackedOnWatch, launchedWatchApp.insert(state.id).inserted {
            launchWatchApp()
        }
    }

    /// How a workout ended here, for a watch that still has it open: the ended session (finished
    /// or closed for idle), or discarded when it's gone (discarded or deleted).
    private func sendClosure(for incoming: WatchLiveSession, local: WorkoutSession?) {
        var state: WatchLiveSession
        if let local, local.endedAt != nil, let ended = WatchLiveSession(session: local) {
            state = ended
        } else if local == nil {
            state = incoming
            state.discarded = true
        } else {
            return
        }
        sendClosure(state)
    }

    /// Sends a closing state as is, skipping the echo check: the watch may have missed the last one.
    func sendClosure(_ state: WatchLiveSession) {
        var state = state
        addWatchFlags(to: &state)
        state.stamp(after: lastState[state.id])
        lastState[state.id] = state
        closed.insert(state.id)
        transmit(state)
    }

    private func transmit(_ state: WatchLiveSession) {
        guard canReachWatch, let data = try? JSONEncoder().encode(state) else { return }
        let session = WCSession.default
        if session.isReachable {
            session.sendMessage([WatchKeys.live: data], replyHandler: nil, errorHandler: nil)
        }
        // Also as the latest context, which reaches the watch later if it isn't running now.
        var payload = session.applicationContext
        payload[WatchKeys.live] = data
        try? session.updateApplicationContext(payload)
    }

    private func launchWatchApp() {
        guard HKHealthStore.isHealthDataAvailable(), canReachWatch else { return }
        Self.startWatchApp(healthStore)
    }

    /// Nonisolated so the completion handler isn't tied to the main actor: HealthKit calls it on
    /// its own queue.
    private nonisolated static func startWatchApp(_ store: HKHealthStore) {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        store.startWatchApp(with: configuration) { _, _ in }
    }

    // MARK: Catching up

    /// Swaps open workouts with the watch: sends the phone's and asks for the watch's. Called when
    /// the app comes to the front, so both show the same workout even if updates were missed.
    func syncWithWatch() {
        guard canReachWatch, WCSession.default.isReachable else { return }
        var message: [String: Any] = [WatchKeys.request: true]
        if let state = currentLiveState(), let data = try? JSONEncoder().encode(state) {
            message[WatchKeys.live] = data
        }
        WCSession.default.sendMessage(message, replyHandler: Self.replyHandler(self), errorHandler: nil)
    }

    /// Built outside the main actor: WatchConnectivity calls it on a background queue.
    private nonisolated static func replyHandler(_ bridge: PhoneWatchBridge) -> ([String: Any]) -> Void {
        { reply in
            guard let data = reply[WatchKeys.live] as? Data else { return }
            Task { @MainActor in bridge.receive(liveData: data) }
        }
    }

    /// The open workout as the phone knows it, for a watch that asks.
    private func currentLiveState() -> WatchLiveSession? {
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        let shown = appState?.activeSession.flatMap { $0.isActive ? $0 : nil }
        guard let open = shown ?? (try? container.mainContext.fetch(descriptor).first),
              !closed.contains(open.id) else { return nil }
        if let last = lastState[open.id], last.isOpen { return last }
        guard var state = WatchLiveSession(session: open), !state.isStale else { return nil }
        addWatchFlags(to: &state)
        return state
    }

    // MARK: Receiving

    private func receive(liveData data: Data) {
        guard let state = try? JSONDecoder().decode(WatchLiveSession.self, from: data) else { return }
        apply(state)
    }

    /// A finished session queued on the watch. Usually the live copy got here first.
    private func receive(sessionData data: Data) {
        guard let completed = try? JSONDecoder().decode(WatchCompletedSession.self, from: data) else { return }
        apply(completed.liveState, isFinal: true)
    }

    /// `isFinal`: the completed copy, which wins over any open state whatever its time.
    private func apply(_ state: WatchLiveSession, isFinal: Bool = false) {
        let id = state.id
        let context = container.mainContext
        let local = try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first

        // Still open on the watch but ended here (finished, closed for idle, discarded or
        // deleted): tell it how, every time, so it closes too even if the last word was lost.
        if state.isOpen, closed.contains(id) || local?.endedAt != nil {
            closed.insert(id)
            sendClosure(for: state, local: local)
            return
        }

        // A closing state always wins over an open one, whatever the clocks say.
        if !isFinal, state.isOpen, let last = lastState[id], last.updatedAt >= state.updatedAt { return }
        // The watch says whether it is recording this workout; the latest word counts.
        if !isFinal {
            if state.trackedOnWatch { trackedOnWatch.insert(id) } else { trackedOnWatch.remove(id) }
            if state.effortUnsupported == true { effortUnsupported.insert(id) } else { effortUnsupported.remove(id) }
        }
        guard !closed.contains(id), !state.isStale else { return }

        // Finished on the phone already: a late copy from the watch can't change it.
        if let local, local.endedAt != nil {
            closed.insert(id)
            return
        }
        if local == nil && !state.isOpen && state.discarded {
            closed.insert(id)
            return
        }

        let setsChanged = lastState[id]?.sets != state.sets
        lastState[id] = state
        let isOnScreen = appState?.activeSession?.id == id

        if state.discarded {
            closed.insert(id)
            if isOnScreen {
                appState?.activeSession = nil
                restTimer?.stop()
                restTimer?.resumeWorkout()
            }
            LiveActivityController.end(sessionID: id)
            _ = try? state.apply(to: context)
            return
        }

        guard let session = try? state.apply(to: context) else { return }
        if setsChanged { remoteSetsRevision += 1 }

        if state.isOpen {
            // Open it here too, unless another workout is already open on the phone.
            if appState?.activeSession == nil {
                appState?.activeSession = session
            }
            if appState?.activeSession?.id == id {
                restTimer?.sync(workout: id, restStartedAt: state.restStartedAt, restEndsAt: state.restEndsAt,
                                pausedAt: state.pausedAt, pausedTotal: state.pausedTotal)
            }
        } else {
            // Finished on the watch. An open SessionView shows the summary itself.
            closed.insert(id)
            if state.abandoned == true { abandoned.insert(id) }
            // Finished by the user on a watch that wasn't recording it: the phone writes it.
            if state.isFinishedByUser, !isFinal, let endedAt = state.endedAt {
                recordFinishedWorkout(id: id, startedAt: state.startedAt, endedAt: endedAt,
                                      setTimes: state.sets.map(\.completedAt))
            }
            if !isOnScreen { LiveActivityController.end(sessionID: id) }
            sendPlan(context: context)
        }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let live = session.receivedApplicationContext[WatchKeys.live] as? Data
        Task { @MainActor in
            self.sendPlan(context: self.container.mainContext)
            if let live { self.receive(liveData: live) }
        }
    }

    /// A watch was paired or the watch app was installed: it needs the plan.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.sentDays = nil
            self.sendPlan(context: self.container.mainContext)
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message[WatchKeys.live] as? Data else { return }
        Task { @MainActor in self.receive(liveData: data) }
    }

    /// The watch came to the front and asks for the open workout.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message[WatchKeys.live] as? Data
        let reply = UncheckedSendable(replyHandler)
        Task { @MainActor in
            if let data { self.receive(liveData: data) }
            let mine = self.currentLiveState().flatMap { try? JSONEncoder().encode($0) }
            reply.value(mine.map { [WatchKeys.live: $0] } ?? [:])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchKeys.live] as? Data else { return }
        Task { @MainActor in self.receive(liveData: data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let effort = userInfo[WatchKeys.effort] as? Data {
            // Rated on the watch, for a workout the phone wrote.
            Task { @MainActor in
                guard let rating = try? JSONDecoder().decode(WorkoutEffort.self, from: effort) else { return }
                self.attachEffort(sessionID: rating.sessionID, score: rating.score)
            }
        }
        guard let data = userInfo[WatchKeys.session] as? Data else { return }
        Task { @MainActor in self.receive(sessionData: data) }
    }
}
