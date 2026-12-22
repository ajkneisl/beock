import Foundation
import SwiftData
import Testing
@testable import BeockKit

@MainActor
struct LiveSessionTests {
    private func makeDay(in context: ModelContext) -> (PlanDay, PlanSlot) {
        let day = PlanDay(name: "Push", order: 0)
        context.insert(day)
        let slot = PlanSlot(day: day, exercise: nil, order: 0, sets: 3, repMin: 8, repMax: 12)
        context.insert(slot)
        try? context.save()
        return (day, slot)
    }

    private func set(_ id: UUID, slot: PlanSlot, number: Int, weight: Double, reps: Int) -> WatchSet {
        WatchSet(id: id, slotID: slot.id, setNumber: number, weight: weight, reps: reps, restSeconds: nil,
                 completedAt: Date(timeIntervalSinceReferenceDate: Double(number)))
    }

    @Test func createsUpdatesAndRemovesSets() throws {
        let container = try BeockSchema.makeContainer(inMemory: true)
        let context = container.mainContext
        let (day, slot) = makeDay(in: context)
        let first = UUID(), second = UUID()

        var state = WatchLiveSession(id: UUID(), dayID: day.id, startedAt: .now, sets: [
            set(first, slot: slot, number: 1, weight: 100, reps: 10),
            set(second, slot: slot, number: 2, weight: 100, reps: 9),
        ])
        let session = try #require(try state.apply(to: context))
        #expect(session.sets.count == 2)
        #expect(session.day?.id == day.id)
        #expect(session.isActive)

        // Edit the first set and undo the second on the other device.
        state.sets = [set(first, slot: slot, number: 1, weight: 105, reps: 8)]
        try state.apply(to: context)
        #expect(session.sets.map(\.id) == [first])
        #expect(session.sets.first?.weight == 105)
        #expect(session.sets.first?.slot?.id == slot.id)

        state.endedAt = .now
        try state.apply(to: context)
        #expect(!session.isActive)
    }

    @Test func discardDeletesSession() throws {
        let container = try BeockSchema.makeContainer(inMemory: true)
        let context = container.mainContext
        let (day, slot) = makeDay(in: context)
        var state = WatchLiveSession(id: UUID(), dayID: day.id, startedAt: .now,
                                     sets: [set(UUID(), slot: slot, number: 1, weight: 50, reps: 10)])
        try state.apply(to: context)
        state.discarded = true
        #expect(try state.apply(to: context) == nil)
        #expect(try context.fetch(FetchDescriptor<WorkoutSession>()).isEmpty)
    }

    @Test func sameStateIgnoresSendTime() {
        let a = WatchLiveSession(id: UUID(), dayID: UUID(), startedAt: .now, sets: [], updatedAt: .distantPast)
        var b = a
        b.updatedAt = .now
        #expect(a.sameState(as: b))
        b.pausedAt = .now
        #expect(!a.sameState(as: b))
    }

    @Test func onlyAUserFinishCountsForHealth() throws {
        var state = WatchLiveSession(id: UUID(), dayID: UUID(), startedAt: .now, sets: [])
        #expect(!state.isFinishedByUser)
        state.endedAt = .now
        #expect(state.isFinishedByUser)

        // An older build's state has no `abandoned` key: still a normal finish.
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        json.removeValue(forKey: "abandoned")
        let old = try JSONDecoder().decode(WatchLiveSession.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.isFinishedByUser)

        state.abandoned = true
        #expect(!state.isFinishedByUser)
        state.abandoned = nil
        state.discarded = true
        #expect(!state.isFinishedByUser)
    }

    /// The phone hides its effort rating on this flag, and older builds don't send it.
    @Test func effortUnsupportedSurvivesSendingAndIsOptional() throws {
        var state = WatchLiveSession(id: UUID(), dayID: UUID(), startedAt: .now, sets: [], trackedOnWatch: true)
        let old = try JSONDecoder().decode(WatchLiveSession.self, from: JSONEncoder().encode(state))
        #expect(old.effortUnsupported == nil)

        state.effortUnsupported = true
        let sent = try JSONDecoder().decode(WatchLiveSession.self, from: JSONEncoder().encode(state))
        #expect(sent.effortUnsupported == true)
        // A change worth sending, so it reaches the phone once the recording starts.
        #expect(!sent.sameState(as: old))
    }

    /// The phone's rounded rest must not be sent back over a +15s, but a +15s must be sent.
    @Test func restRoundingIsNotAChangeButExtendingIs() {
        let start = Date.now
        let state = WatchLiveSession(id: UUID(), dayID: UUID(), startedAt: start, sets: [], restStartedAt: start,
                                     restEndsAt: start.addingTimeInterval(105.4))
        var other = state
        other.restEndsAt = start.addingTimeInterval(105)
        #expect(state.sameState(as: other))
        other.restEndsAt = start.addingTimeInterval(120.4)
        #expect(!state.sameState(as: other))
        other.restEndsAt = nil
        #expect(!state.sameState(as: other))
    }

    @Test func stampIsNewerThanAClockRunningAhead() {
        var state = WatchLiveSession(id: UUID(), dayID: UUID(), startedAt: .now, sets: [])
        var last = state
        last.updatedAt = .now.addingTimeInterval(30)
        state.stamp(after: last)
        #expect(state.updatedAt > last.updatedAt)
    }

    @Test func layoutOrdersSlotsAndLimitsSets() {
        let a = UUID(), b = UUID(), c = UUID()
        #expect(WorkoutLayout().ordered([a, b, c]) { $0 } == [a, b, c])
        #expect(WorkoutLayout(order: [c, a]).ordered([a, b, c]) { $0 } == [c, a, b])

        var layout = WorkoutLayout()
        layout.adjustSets(for: a, by: 1, planned: 3, done: 0)
        #expect(layout.setCount(for: a, planned: 3) == 4)
        layout.adjustSets(for: a, by: -1, planned: 3, done: 0)
        #expect(layout.isEmpty)
        layout.adjustSets(for: a, by: -3, planned: 3, done: 2)
        #expect(layout.setCount(for: a, planned: 3) == 2)
    }

    @Test func layoutIsMirroredWithoutChangingThePlan() throws {
        let container = try BeockSchema.makeContainer(inMemory: true)
        let context = container.mainContext
        let (day, slot) = makeDay(in: context)
        let second = PlanSlot(day: day, exercise: nil, order: 1, sets: 2, repMin: 8, repMax: 12)
        context.insert(second)
        try context.save()

        var state = WatchLiveSession(id: UUID(), dayID: day.id, startedAt: .now, sets: [],
                                     layout: WorkoutLayout(order: [second.id, slot.id], sets: [slot.id: 4]))
        state = try JSONDecoder().decode(WatchLiveSession.self, from: JSONEncoder().encode(state))
        let session = try #require(try state.apply(to: context))
        #expect(session.orderedSlots.map(\.id) == [second.id, slot.id])
        #expect(session.setCount(for: slot) == 4)
        #expect(slot.sets == 3)
        #expect(day.activeSlots.map(\.id) == [slot.id, second.id])
        #expect(WatchLiveSession(session: session)?.layout == state.layout)

        // Put back to the plan on the other device.
        state.layout = nil
        try state.apply(to: context)
        #expect(session.layout.isEmpty)
    }

    @Test func decodesSetWithoutID() throws {
        let json = #"{"slotID":"6F9619FF-8B86-D011-B42D-00C04FC964FF","setNumber":1,"weight":50,"reps":8,"completedAt":0}"#
        let set = try JSONDecoder().decode(WatchSet.self, from: Data(json.utf8))
        #expect(set.reps == 8)
    }
}
