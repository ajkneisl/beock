import BeockKit
import Foundation
import SwiftUI
import WatchKit

/// An in-progress session on the watch. Mirrors the phone's SessionView rules: prefill from the
/// plan's advice, follow what you just lifted, hand off within supersets, then rest. The same
/// workout can be open on the phone: `onChange` reports changes made here, `apply` takes theirs.
@Observable
final class WatchSessionModel {
    let id: UUID
    let day: WatchDay
    let startedAt: Date
    /// Called after a change made on the watch (not for drafts, which stay local).
    @ObservationIgnored var onChange: (() -> Void)?
    private(set) var logged: [WatchSet] = []
    private(set) var focusedIndex = 0
    /// The day's exercises with this workout's order and set counts.
    private(set) var slots: [WatchSlot]
    private var layout = WorkoutLayout()
    var draftWeight: Double = 0
    var draftReps: Int = 8

    /// Rest countdown. `restEndsAt` moves when +15s is tapped.
    private(set) var restStartedAt: Date?
    private(set) var restEndsAt: Date? {
        didSet { if restEndsAt != oldValue { scheduleRestAlarm() } }
    }

    private(set) var pausedAt: Date? {
        didSet { if pausedAt != oldValue { scheduleRestAlarm() } }
    }
    @ObservationIgnored private var restAlarm: Task<Void, Never>?
    private var pausedTotal: TimeInterval = 0

    init(day: WatchDay, live: WatchLiveSession? = nil) {
        self.id = live?.id ?? UUID()
        self.day = day
        self.slots = day.slots
        self.startedAt = live?.startedAt ?? .now
        if let live { take(live) }
        focusedIndex = nextIncompleteIndex(after: nil) ?? 0
        loadDraft()
        scheduleRestAlarm()
    }

    /// The workout ended (here or on the phone): no rest alarm after that.
    func close() {
        restAlarm?.cancel()
        restAlarm = nil
    }

    /// Ends the rest on time with taps on the wrist, whether or not the workout screen is up.
    /// Waits while paused. Runs in the background too, since the workout session keeps the app alive.
    private func scheduleRestAlarm() {
        restAlarm?.cancel()
        guard let end = restEndsAt, pausedAt == nil else { return }
        restAlarm = Task { [weak self] in
            let wait = end.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self, self.restEndsAt == end, self.pausedAt == nil else { return }
            Self.playRestOver()
            self.stopRest()
        }
    }

    /// Two strong taps, so rest ending can't be confused with a single notification tap.
    private static func playRestOver() {
        let device = WKInterfaceDevice.current()
        device.play(.notification)
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            device.play(.notification)
        }
    }

    // MARK: Phone sync

    /// `recording`: the Health recording for this workout is running here, so the watch writes it.
    func liveState(recording: Bool, endedAt: Date? = nil, discarded: Bool = false,
                   abandoned: Bool = false) -> WatchLiveSession {
        WatchLiveSession(id: id, dayID: day.id, startedAt: startedAt, sets: logged, restStartedAt: restStartedAt,
                         restEndsAt: restEndsAt, pausedAt: pausedAt, pausedTotal: pausedTotal, endedAt: endedAt,
                         discarded: discarded, trackedOnWatch: recording, abandoned: abandoned ? true : nil,
                         effortUnsupported: recording && !WorkoutManager.canSaveEffort ? true : nil,
                         layout: layout.isEmpty ? nil : layout)
    }

    /// Takes the state the phone sent, then moves to where the workout is now if the sets changed.
    func apply(_ live: WatchLiveSession) {
        let setsChanged = live.sets != logged
        let restRanOut = !setsChanged && restJustRanOut(in: live)
        let countsChanged = (live.layout?.sets ?? [:]) != layout.sets
        take(live)
        if restRanOut { Self.playRestOver() }
        guard setsChanged else {
            if countsChanged { leaveFinishedExercise() }
            return
        }
        guard let last = logged.last, let index = slots.firstIndex(where: { $0.id == last.slotID }) else {
            focus(index: nextIncompleteIndex(after: nil) ?? 0)
            return
        }
        advance(from: index)
    }

    /// The phone's countdown ends at the same moment as this one. When its update gets here first,
    /// taking it cancels the alarm, so the taps have to be played for it.
    private func restJustRanOut(in live: WatchLiveSession) -> Bool {
        guard let end = restEndsAt, pausedAt == nil, live.restEndsAt == nil, live.pausedAt == nil else { return false }
        return (-1...30).contains(Date.now.timeIntervalSince(end))
    }

    private func take(_ live: WatchLiveSession) {
        logged = live.sets
        restStartedAt = live.restStartedAt
        restEndsAt = live.restEndsAt
        pausedAt = live.pausedAt
        pausedTotal = live.pausedTotal
        use(live.layout ?? WorkoutLayout())
    }

    private func changed() {
        onChange?()
    }

    var focusedSlot: WatchSlot? { slots.indices.contains(focusedIndex) ? slots[focusedIndex] : nil }

    func sets(for slot: WatchSlot) -> [WatchSet] {
        logged.filter { $0.slotID == slot.id }
    }

    var nextSetNumber: Int {
        focusedSlot.map { min(sets(for: $0).count + 1, max($0.sets, 1)) } ?? 1
    }

    /// Weight shown in the exercise list: the draft if focused, else what was logged or advised.
    func plannedWeight(for slot: WatchSlot) -> Double? {
        if slot.id == focusedSlot?.id { return draftWeight }
        return sets(for: slot).last?.weight ?? slot.prefill.first?.weight
    }

    var totalSets: Int { slots.reduce(0) { $0 + $1.sets } }

    var isComplete: Bool {
        !slots.isEmpty && slots.allSatisfy { sets(for: $0).count >= $0.sets }
    }

    // MARK: Elapsed time and pause

    var isPaused: Bool { pausedAt != nil }

    func elapsed(at date: Date) -> TimeInterval {
        let pausedNow = pausedAt.map { date.timeIntervalSince($0) } ?? 0
        return max(0, date.timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }

    func pause() {
        guard pausedAt == nil else { return }
        pausedAt = .now
        changed()
    }

    /// Rest is frozen while paused, as on the phone: resuming moves it forward by the pause.
    func resume() {
        guard let pausedAt else { return }
        let paused = Date.now.timeIntervalSince(pausedAt)
        pausedTotal += paused
        self.pausedAt = nil
        restStartedAt = restStartedAt?.addingTimeInterval(paused)
        restEndsAt = restEndsAt?.addingTimeInterval(paused)
        changed()
    }

    // MARK: Rest

    var isResting: Bool { restEndsAt != nil }

    func restRemaining(at date: Date) -> TimeInterval {
        guard let restEndsAt else { return 0 }
        return max(0, restEndsAt.timeIntervalSince(pausedAt.map { min($0, date) } ?? date))
    }

    /// 0...1 of the rest that has gone by.
    func restProgress(at date: Date) -> Double {
        guard let restStartedAt, let restEndsAt else { return 1 }
        let total = restEndsAt.timeIntervalSince(restStartedAt)
        guard total > 0 else { return 1 }
        let now = pausedAt.map { min($0, date) } ?? date
        return min(1, max(0, now.timeIntervalSince(restStartedAt) / total))
    }

    func extendRest(by seconds: TimeInterval) {
        guard let restEndsAt else { return }
        // While paused the countdown is frozen at `pausedAt`, so that is "now" for it.
        self.restEndsAt = max(restEndsAt, pausedAt ?? .now).addingTimeInterval(seconds)
        changed()
    }

    func stopRest() {
        guard restEndsAt != nil else { return }
        restStartedAt = nil
        restEndsAt = nil
        changed()
    }

    /// What comes after the set on screen: the superset partner, rest, or nothing.
    var nextUp: String {
        guard let slot = focusedSlot else { return "" }
        let done = sets(for: slot).count + 1
        if let partner = supersetPartner(of: slot), sets(for: slots[partner]).count < min(done, slots[partner].sets) {
            return slots[partner].name
        }
        let othersDone = slots.allSatisfy { $0.id == slot.id || sets(for: $0).count >= $0.sets }
        if othersDone && done >= slot.sets { return "Finish" }
        return slot.restSeconds > 0 ? "Recovery \(slot.restSeconds.watchClock)" : "Next set"
    }

    // MARK: Order and set counts (this workout only)

    func canAdjustSets(of slot: WatchSlot, by change: Int) -> Bool {
        WorkoutLayout.allowedSets(done: sets(for: slot).count).contains(slot.sets + change)
    }

    func adjustSets(of slot: WatchSlot, by change: Int) {
        guard canAdjustSets(of: slot, by: change),
              let planned = day.slots.first(where: { $0.id == slot.id })?.sets else { return }
        var new = layout
        new.adjustSets(for: slot.id, by: change, planned: planned, done: sets(for: slot).count)
        use(new)
        leaveFinishedExercise()
        changed()
    }

    func moveExercises(from source: IndexSet, to destination: Int) {
        var ids = slots.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        guard ids != slots.map(\.id) else { return }
        var new = layout
        new.order = ids == day.slots.map(\.id) ? [] : ids
        use(new)
        changed()
    }

    /// Rebuilds `slots`, staying on the same exercise.
    private func use(_ new: WorkoutLayout) {
        guard new != layout else { return }
        let focusedID = focusedSlot?.id
        layout = new
        slots = new.ordered(day.slots) { $0.id }.map { slot in
            var slot = slot
            slot.sets = new.setCount(for: slot.id, planned: slot.sets)
            return slot
        }
        if let index = slots.firstIndex(where: { $0.id == focusedID }) { focusedIndex = index }
    }

    /// After set counts change: if the exercise on screen has none left, go to one that does. With
    /// none left anywhere there is nothing to rest for.
    private func leaveFinishedExercise() {
        if isComplete {
            restStartedAt = nil
            restEndsAt = nil
        } else if let slot = focusedSlot, sets(for: slot).count >= slot.sets,
                  let next = nextIncompleteIndex(after: focusedIndex) {
            focus(index: next)
        }
    }

    // MARK: Editing

    func focus(index: Int) {
        guard slots.indices.contains(index) else { return }
        focusedIndex = index
        loadDraft()
    }

    func adjustWeight(by steps: Int) {
        let grid = focusedSlot?.weightSteps ?? WeightSteps(start: 0, step: 5)
        draftWeight = grid.moved(draftWeight, by: steps)
    }

    func adjustReps(by steps: Int) {
        draftReps = max(0, draftReps + steps)
    }

    /// Moves on to the next exercise that still has sets left, without logging.
    func skipExercise() {
        stopRest()
        if let next = nextIncompleteIndex(after: focusedIndex), next != focusedIndex {
            focus(index: next)
        }
    }

    private func loadDraft() {
        guard let slot = focusedSlot else { return }
        let done = sets(for: slot)
        let index = min(done.count, max(slot.prefill.count - 1, 0))
        let prefill = slot.prefill.indices.contains(index) ? slot.prefill[index] : SetPrefill(weight: nil, reps: slot.repMin)
        draftWeight = done.last?.weight ?? prefill.weight ?? slot.baseWeight
        draftReps = prefill.reps
    }

    func log() {
        guard let slot = focusedSlot else { return }
        let now = Date.now
        let previous = logged.map(\.completedAt).max()
        let rest = previous.map { Int(now.timeIntervalSince($0)) }.flatMap { $0 < 15 * 60 ? $0 : nil }
        logged.append(WatchSet(slotID: slot.id, setNumber: sets(for: slot).count + 1, weight: draftWeight,
                               reps: draftReps, restSeconds: rest, completedAt: now))

        let handsOff = supersetPartner(of: slot).map {
            sets(for: slots[$0]).count < min(sets(for: slot).count, slots[$0].sets)
        } ?? false
        if handsOff || isComplete || slot.restSeconds <= 0 {
            restStartedAt = nil
            restEndsAt = nil
        } else {
            restStartedAt = now
            restEndsAt = now.addingTimeInterval(TimeInterval(slot.restSeconds))
        }
        advance(from: focusedIndex)
        changed()
    }

    /// Focus after a set of `slots[index]`: the superset partner if it's behind, the next
    /// exercise once this one is done, otherwise the next set here.
    private func advance(from index: Int) {
        let slot = slots[index]
        if let partner = supersetPartner(of: slot),
           sets(for: slots[partner]).count < min(sets(for: slot).count, slots[partner].sets) {
            focus(index: partner)
        } else if sets(for: slot).count >= slot.sets {
            focus(index: nextIncompleteIndex(after: index) ?? index)
        } else if let group = slot.supersetGroup,
                  let first = slots.firstIndex(where: { $0.supersetGroup == group }), first != index {
            focus(index: first)
        } else {
            focus(index: index)
        }
    }

    func undoLast() {
        guard !logged.isEmpty else { return }
        let removed = logged.removeLast()
        if let index = slots.firstIndex(where: { $0.id == removed.slotID }) { focus(index: index) }
        restStartedAt = nil
        restEndsAt = nil
        changed()
    }

    private func supersetPartner(of slot: WatchSlot) -> Int? {
        guard let group = slot.supersetGroup else { return nil }
        let members = slots.indices.filter { slots[$0].supersetGroup == group }
        guard members.count > 1, let position = members.firstIndex(where: { slots[$0].id == slot.id }) else { return nil }
        return members[(position + 1) % members.count]
    }

    private func nextIncompleteIndex(after index: Int?) -> Int? {
        guard !slots.isEmpty else { return nil }
        let start = index.map { $0 + 1 } ?? 0
        let order = Array(start..<slots.count) + Array(0..<min(start, slots.count))
        return order.first { sets(for: slots[$0]).count < slots[$0].sets }
    }

    func finish() -> WatchCompletedSession {
        WatchCompletedSession(id: id, dayID: day.id, startedAt: startedAt, endedAt: .now, sets: logged)
    }
}

extension WatchDay {
    /// Rough length: about 45 s per set, the planned rest (once per superset round), and a minute
    /// to set up each exercise. Rounded to 5 minutes.
    var estimatedMinutes: Int {
        var seconds = 0
        var seenGroups = Set<String>()
        for slot in slots {
            seconds += slot.sets * 45 + 60
            if let group = slot.supersetGroup {
                guard seenGroups.insert(group).inserted else { continue }
                let members = slots.filter { $0.supersetGroup == group }
                let rounds = members.map(\.sets).max() ?? slot.sets
                seconds += rounds * (members.map(\.restSeconds).max() ?? slot.restSeconds)
            } else {
                seconds += slot.sets * slot.restSeconds
            }
        }
        let minutes = Double(seconds) / 60
        return max(5, Int((minutes / 5).rounded()) * 5)
    }
}
