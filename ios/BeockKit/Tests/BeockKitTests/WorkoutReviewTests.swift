import Foundation
import Testing
@testable import BeockKit

struct WorkoutReviewTests {
    let push = DayInfo(id: UUID(), name: "Push", order: 1)

    func slot(_ name: String, order: Int, sets: Int = 3, repMax: Int = 10) -> SlotInfo {
        SlotInfo(id: UUID(), dayID: push.id, dayName: "Push", exerciseName: name, muscle: .chest, order: order,
                 sets: sets, repMin: 8, repMax: repMax, increment: 5)
    }

    func session(_ day: Int, _ entries: [(SlotInfo, Double, [Int])]) -> SessionInfo {
        let start = Date(timeIntervalSinceReferenceDate: Double(day) * 86400)
        return SessionInfo(id: UUID(), dayID: push.id, startedAt: start, endedAt: start.addingTimeInterval(3600), sets:
            entries.flatMap { slot, weight, reps in
                reps.enumerated().map { SetInfo(slotID: slot.id, setNumber: $0.offset + 1, weight: weight, reps: $0.element, completedAt: start) }
            })
    }

    @Test func comparesToThePreviousSessionAndSuggestsOneThing() {
        let press = slot("Chest press", order: 1)
        let fly = slot("Cable fly", order: 2)
        let dip = slot("Dip", order: 3)
        let first = session(1, [(press, 200, [10, 9, 8]), (fly, 50, [12, 12, 12]), (dip, 0, [10, 10, 10])])
        let second = session(8, [(press, 200, [10, 10, 10]), (fly, 50, [11, 10, 10]), (dip, 0, [10, 10, 10])])
        let snapshot = TrainingSnapshot(days: [push], slots: [press, fly, dip], sessions: [first, second])

        let review = WorkoutReview(session: second, snapshot: snapshot)
        #expect(review.lines.map(\.change) == ["+3 reps", "−5 reps", "Same reps"])
        #expect(review.headline == "1 up, 1 down")
        // Every press set hit the top of 8-10: progression wins over the dip.
        #expect(review.suggestion == "Next time: Chest press 200 → 205 lb. Every set hit 10.")

        // The first time there's nothing to compare against.
        let opening = WorkoutReview(session: first, snapshot: snapshot)
        #expect(opening.headline == "First time logged")
        #expect(opening.lines.allSatisfy { $0.trend == .new })
    }

    @Test func weightChangesAndDrops() {
        let press = slot("Chest press", order: 1)
        let a = session(1, [(press, 200, [10, 10, 10])])
        let b = session(8, [(press, 205, [8, 8, 7])])
        let c = session(15, [(press, 205, [8, 7, 6])])
        let snapshot = TrainingSnapshot(days: [push], slots: [press], sessions: [a, b, c])
        #expect(WorkoutReview(session: b, snapshot: snapshot).lines.first?.change == "200 → 205 lb")
        let slipped = WorkoutReview(session: c, snapshot: snapshot)
        #expect(slipped.headline == "Down on 1 of 1")
        #expect(slipped.suggestion == "Chest press slipped 2 reps. Stay at 205 lb and match last time.")
    }
}
