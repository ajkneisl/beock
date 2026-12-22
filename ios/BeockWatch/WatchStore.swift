import BeockKit
import Foundation
import HealthKit
import WatchConnectivity

/// Receives the plan from the phone (cached on disk for offline use), keeps the open workout in
/// step with the phone, and queues finished sessions back with transferUserInfo, which survives
/// missing connectivity. The open workout is saved to disk, so it survives the app relaunching.
@Observable
final class WatchStore: NSObject, WCSessionDelegate {
    private(set) var plan: WatchPlan?
    private(set) var pendingTransfers = 0
    /// The open workout, started here or on the phone. Stays open when its screen is closed.
    private(set) var session: WatchSessionModel?
    /// Whether the workout screen is up. Closing it only hides the workout; coming back to the
    /// app or tapping Resume shows it again.
    var isShowingSession = false
    /// Asks for the 1-10 effort rating after the user finishes a workout here.
    var effortPrompt: EffortPrompt?

    struct EffortPrompt: Identifiable, Hashable {
        let id: UUID
        /// The watch wrote the workout (else the phone did, and the rating is sent there).
        let writtenHere: Bool
    }

    @ObservationIgnored private let workout: WorkoutManager
    /// Latest state per session, sent or received, to drop echoes and out-of-order copies.
    @ObservationIgnored private var lastState: [UUID: WatchLiveSession] = [:]
    /// A phone workout whose day isn't in the cached plan yet; retried when the plan arrives.
    @ObservationIgnored private var waitingForPlan: WatchLiveSession?
    @ObservationIgnored private let closed = RecentSessionIDs(key: RecentSessionIDs.closed)
    /// Closes the open workout once nothing has been logged for an hour, so a forgotten one
    /// can't keep recording.
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    /// Workouts this watch wrote to Health, and ratings waiting for their workout.
    @ObservationIgnored private var written: [UUID: HKWorkout] = [:]
    @ObservationIgnored private var pendingEffort: [UUID: Int] = [:]

    private static var planURL: URL {
        URL.documentsDirectory.appending(path: "plan.json")
    }

    private static var liveURL: URL {
        URL.documentsDirectory.appending(path: "live.json")
    }

    private static var endingsURL: URL {
        URL.documentsDirectory.appending(path: "endings.json")
    }

    /// How the last few workouts ended here, kept on disk, so a phone that missed it (and still
    /// shows the workout open) can be told again.
    @ObservationIgnored private lazy var endings: [WatchLiveSession] =
        (try? JSONDecoder().decode([WatchLiveSession].self, from: Data(contentsOf: Self.endingsURL))) ?? []

    private func remember(ending state: WatchLiveSession) {
        endings.removeAll { $0.id == state.id }
        endings = Array((endings + [state]).suffix(10))
        if let data = try? JSONEncoder().encode(endings) { try? data.write(to: Self.endingsURL, options: .atomic) }
    }

    init(workout: WorkoutManager) {
        self.workout = workout
        super.init()
        loadCachedPlan()
        restoreSavedWorkout()
        recoverRecording()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Workout

    func start(day: WatchDay) {
        if session != nil {
            isShowingSession = true
            return
        }
        open(WatchSessionModel(day: day))
    }

    /// The app came to the front: show the open workout and catch up with the phone.
    func becameActive() {
        if session != nil { isShowingSession = true }
        recoverRecording()
        syncWithPhone()
    }

    /// Makes sure a Health recording runs only for the open workout. With one open, its recording
    /// is reattached (or started). With none, any recording still running, in memory or left by
    /// an earlier run of the app, is stopped and discarded, so it can't keep filling the rings.
    func recoverRecording() {
        if let model = session {
            let id = model.id, startedAt = model.startedAt
            Task { await workout.start(for: id, startedAt: startedAt) }
        } else if workout.isRunning {
            workout.discard()
        } else {
            Task { await workout.discardLeftover() }
        }
    }

    /// The user finished the workout here: saved on both devices and written to Health once, by
    /// the watch if it is recording it, otherwise by the phone (told by `trackedOnWatch: false`).
    func finish() {
        guard let model = session else { return }
        // Discarded on the phone while out of reach: honour that instead of saving.
        if phoneState(for: model.id)?.discarded == true {
            closed.insert(model.id)
            close()
            workout.discard()
            return
        }
        let recording = workout.isRecording(for: model.id)
        let completed = model.finish()
        publish(model.liveState(recording: recording, endedAt: completed.endedAt))
        closed.insert(model.id)
        send(completed)
        // Before closing, so the screen moves straight from the workout to the rating. Not asked
        // when the watch wrote the workout but is too old to save a rating with it.
        if !recording || WorkoutManager.canSaveEffort {
            effortPrompt = EffortPrompt(id: model.id, writtenHere: recording)
        }
        close()
        saveToHealth(id: model.id, startedAt: model.startedAt, setTimes: completed.sets.map(\.completedAt))
    }

    private func saveToHealth(id: UUID, startedAt: Date, setTimes: [Date]) {
        Task {
            guard let saved = await workout.finish(workout: id, startedAt: startedAt, setTimes: setTimes) else { return }
            written[id] = saved
            if let score = pendingEffort.removeValue(forKey: id) { await workout.saveEffort(score, for: saved) }
        }
    }

    /// The rating from the screen after Finish, or nil when skipped.
    func rateEffort(_ score: Int?) {
        guard let prompt = effortPrompt else { return }
        effortPrompt = nil
        guard let score else { return }
        if prompt.writtenHere {
            attachEffort(sessionID: prompt.id, score: score)
        } else if let data = try? JSONEncoder().encode(WorkoutEffort(sessionID: prompt.id, score: score)) {
            // The phone wrote this workout: send the rating there (queued, so it gets there).
            WCSession.default.transferUserInfo([WatchKeys.effort: data])
        }
    }

    private func attachEffort(sessionID id: UUID, score: Int) {
        if let saved = written[id] {
            Task { await workout.saveEffort(score, for: saved) }
        } else {
            pendingEffort[id] = score
        }
    }

    /// Nothing logged for an hour. If the phone already finished or discarded it while out of
    /// reach, do what it did. Otherwise close it keeping the sets, and write nothing to Health:
    /// only a workout the user finishes is written.
    private func closeIdle() {
        guard let model = session else { return }
        if let phone = phoneState(for: model.id), !phone.isOpen {
            apply(phone)
            if session?.id != model.id { return }
        }
        if model.logged.isEmpty {
            discard()
            return
        }
        let completed = model.finish()
        publish(model.liveState(recording: false, endedAt: completed.endedAt, abandoned: true))
        closed.insert(model.id)
        send(completed)
        close()
        workout.discard()
    }

    /// The phone's latest context, if it is about this workout.
    private func phoneState(for id: UUID) -> WatchLiveSession? {
        guard WCSession.isSupported(),
              let data = WCSession.default.receivedApplicationContext[WatchKeys.live] as? Data,
              let state = try? JSONDecoder().decode(WatchLiveSession.self, from: data),
              state.id == id
        else { return nil }
        return state
    }

    /// Throws the workout away here and on the phone. Nothing is written to Health.
    func discard() {
        guard let model = session else { return }
        publish(model.liveState(recording: false, discarded: true))
        closed.insert(model.id)
        close()
        workout.discard()
    }

    private func open(_ model: WatchSessionModel) {
        model.onChange = { [weak self, weak model] in
            guard let self, let model else { return }
            self.publish(self.currentState(of: model))
        }
        session = model
        isShowingSession = true
        publish(currentState(of: model))
        save(lastState[model.id])
        let id = model.id, startedAt = model.startedAt
        Task {
            await workout.start(for: id, startedAt: startedAt)
            // Tell the phone whether the watch is recording it (and so writes it to Health).
            if let model = self.session, model.id == id { self.publish(self.currentState(of: model)) }
        }
        startWatchdog()
    }

    private func currentState(of model: WatchSessionModel) -> WatchLiveSession {
        model.liveState(recording: workout.isRecording(for: model.id))
    }

    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, let model = self.session else { return }
                let setTimes = model.logged.map(\.completedAt)
                guard HealthWorkoutPolicy.isAbandoned(startedAt: model.startedAt, setTimes: setTimes) else { continue }
                self.closeIdle()
                return
            }
        }
    }

    private func close() {
        watchdog?.cancel()
        watchdog = nil
        session?.close()
        session = nil
        isShowingSession = false
        try? FileManager.default.removeItem(at: Self.liveURL)
    }

    // MARK: Saved workout

    private func save(_ state: WatchLiveSession?) {
        guard let state, state.isOpen, state.id == session?.id,
              let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: Self.liveURL, options: .atomic)
    }

    /// Reopens the workout that was open when the app last quit.
    private func restoreSavedWorkout() {
        guard let data = try? Data(contentsOf: Self.liveURL),
              let state = try? JSONDecoder().decode(WatchLiveSession.self, from: data),
              state.isOpen, !state.isStale, !closed.contains(state.id)
        else {
            try? FileManager.default.removeItem(at: Self.liveURL)
            return
        }
        apply(state)
    }

    // MARK: Sending

    private func publish(_ state: WatchLiveSession) {
        var state = state
        if let last = lastState[state.id], last.sameState(as: state) { return }
        state.stamp(after: lastState[state.id])
        lastState[state.id] = state
        save(state)
        if !state.isOpen { remember(ending: state) }
        transmit(state)
    }

    private func transmit(_ state: WatchLiveSession) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              let data = try? JSONEncoder().encode(state) else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage([WatchKeys.live: data], replyHandler: nil, errorHandler: nil)
        }
        // Also as the latest context, which reaches the phone later if it can't be reached now.
        try? WCSession.default.updateApplicationContext([WatchKeys.live: data])
    }

    func send(_ completed: WatchCompletedSession) {
        guard let data = try? JSONEncoder().encode(completed) else { return }
        // Keep a local copy until the phone has it, in case the app is killed mid-transfer.
        try? data.write(to: URL.documentsDirectory.appending(path: "session-\(completed.id.uuidString).json"))
        WCSession.default.transferUserInfo([WatchKeys.session: data])
        pendingTransfers = WCSession.default.outstandingUserInfoTransfers.count
    }

    // MARK: Receiving

    private func loadCachedPlan() {
        guard let data = try? Data(contentsOf: Self.planURL) else { return }
        plan = try? JSONDecoder().decode(WatchPlan.self, from: data)
    }

    private func receive(planData data: Data) {
        guard let decoded = try? JSONDecoder().decode(WatchPlan.self, from: data) else { return }
        plan = decoded
        try? data.write(to: Self.planURL, options: .atomic)
        if let waiting = waitingForPlan {
            waitingForPlan = nil
            apply(waiting)
        }
    }

    private func receive(liveData data: Data) {
        guard let state = try? JSONDecoder().decode(WatchLiveSession.self, from: data) else { return }
        apply(state)
    }

    private func apply(_ state: WatchLiveSession) {
        let id = state.id
        // Still open on the phone but ended here: tell it how, every time, so it closes too.
        if state.isOpen, closed.contains(id) {
            if var ending = endings.last(where: { $0.id == id }) {
                ending.stamp(after: state)
                lastState[id] = ending
                transmit(ending)
            }
            return
        }
        // A closing state always wins over an open one, whatever the clocks say: a set logged
        // here a moment after the phone finished must not cancel the finish.
        if state.isOpen, let last = lastState[id], last.updatedAt >= state.updatedAt { return }
        guard !closed.contains(id) else { return }

        if let model = session, model.id == id {
            lastState[id] = state
            guard state.isOpen else {
                // Finished or discarded on the phone.
                closed.insert(id)
                close()
                // Written to Health only when the user finished it on the phone.
                if !state.isFinishedByUser {
                    workout.discard()
                } else {
                    saveToHealth(id: id, startedAt: model.startedAt, setTimes: state.sets.map(\.completedAt))
                }
                return
            }
            let wasPaused = model.isPaused
            model.apply(state)
            save(state)
            if model.isPaused != wasPaused {
                model.isPaused ? workout.pause() : workout.resume()
            }
            return
        }

        guard state.isOpen else {
            closed.insert(id)
            return
        }
        guard !state.isStale else { return }
        // A workout with sets logged here wins over a new one from the phone.
        if let current = session, !current.logged.isEmpty { return }
        guard let day = plan?.days.first(where: { $0.id == state.dayID }) else {
            waitingForPlan = state
            return
        }
        // An empty workout started here gives way to the phone's.
        if let current = session {
            publish(current.liveState(recording: false, discarded: true))
            closed.insert(current.id)
        }
        lastState[id] = state
        open(WatchSessionModel(day: day, live: state))
    }

    private func transferFinished(sessionData data: Data) {
        if let completed = try? JSONDecoder().decode(WatchCompletedSession.self, from: data) {
            try? FileManager.default.removeItem(at: URL.documentsDirectory.appending(path: "session-\(completed.id.uuidString).json"))
        }
        pendingTransfers = WCSession.default.outstandingUserInfoTransfers.count
    }

    // MARK: Catching up

    /// Swaps open workouts with the phone: sends the watch's and asks for the phone's.
    private func syncWithPhone() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable else { return }
        var message: [String: Any] = [WatchKeys.request: true]
        if let data = currentState().flatMap({ try? JSONEncoder().encode($0) }) {
            message[WatchKeys.live] = data
        }
        WCSession.default.sendMessage(message, replyHandler: Self.replyHandler(self), errorHandler: nil)
    }

    /// Built outside the main actor: WatchConnectivity calls it on a background queue.
    private nonisolated static func replyHandler(_ store: WatchStore) -> ([String: Any]) -> Void {
        { reply in
            let payload = Payload(reply)
            Task { @MainActor in store.receive(payload: payload.value) }
        }
    }

    private func currentState() -> WatchLiveSession? {
        guard let model = session else { return nil }
        publish(currentState(of: model))
        return lastState[model.id]
    }

    /// Plan first, so a workout in the same payload finds its day.
    private func receive(payload: [String: Data]) {
        if let plan = payload[WatchKeys.plan] { receive(planData: plan) }
        if let live = payload[WatchKeys.live] { receive(liveData: live) }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let payload = Payload(session.receivedApplicationContext)
        Task { @MainActor in self.receive(payload: payload.value) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let payload = Payload(applicationContext)
        Task { @MainActor in self.receive(payload: payload.value) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let payload = Payload(message)
        Task { @MainActor in self.receive(payload: payload.value) }
    }

    /// The phone came to the front and asks for the open workout.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let payload = Payload(message)
        let reply = UncheckedSendable(replyHandler)
        Task { @MainActor in
            self.receive(payload: payload.value)
            let mine = self.currentState().flatMap { try? JSONEncoder().encode($0) }
            reply.value(mine.map { [WatchKeys.live: $0] } ?? [:])
        }
    }

    /// A rating from the phone, for a workout this watch wrote.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchKeys.effort] as? Data else { return }
        Task { @MainActor in
            guard let rating = try? JSONDecoder().decode(WorkoutEffort.self, from: data) else { return }
            self.attachEffort(sessionID: rating.sessionID, score: rating.score)
        }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard error == nil, let data = userInfoTransfer.userInfo[WatchKeys.session] as? Data else { return }
        Task { @MainActor in self.transferFinished(sessionData: data) }
    }
}

/// Only Data values from a WatchConnectivity dictionary, which can cross to the main actor.
private nonisolated struct Payload: Sendable {
    let value: [String: Data]

    init(_ dictionary: [String: Any]) {
        value = dictionary.compactMapValues { $0 as? Data }
    }
}
