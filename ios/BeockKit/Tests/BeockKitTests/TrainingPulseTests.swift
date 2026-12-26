import Foundation
import Testing
@testable import BeockKit

struct TrainingPulseTests {
    let calendar: Calendar = {
        var c = Calendar.beock
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let push = DayInfo(id: UUID(), name: "Push", order: 1, weekday: 2)
    let pull = DayInfo(id: UUID(), name: "Pull", order: 2, weekday: 4)
    let legs = DayInfo(id: UUID(), name: "Legs", order: 3, weekday: 6)
    let press: SlotInfo
    let row: SlotInfo
    let squat: SlotInfo

    init() {
        press = SlotInfo(id: UUID(), dayID: push.id, dayName: "Push", exerciseName: "Press", muscle: .chest, order: 1, sets: 3, repMin: 8, repMax: 10)
        row = SlotInfo(id: UUID(), dayID: pull.id, dayName: "Pull", exerciseName: "Row", muscle: .back, order: 1, sets: 3, repMin: 8, repMax: 10)
        squat = SlotInfo(id: UUID(), dayID: legs.id, dayName: "Legs", exerciseName: "Squat", muscle: .quads, order: 1, sets: 3, repMin: 5, repMax: 8)
    }

    func date(_ s: String, hour: Int = 12) -> Date {
        ISO8601DateFormatter().date(from: String(format: "%@T%02d:00:00Z", s, hour))!
    }

    func session(_ day: DayInfo, _ when: String, _ slot: SlotInfo, _ weight: Double, _ reps: [Int]) -> SessionInfo {
        let start = date(when, hour: 8)
        return SessionInfo(id: UUID(), dayID: day.id, startedAt: start, endedAt: start.addingTimeInterval(2400),
                           sets: reps.enumerated().map {
            SetInfo(slotID: slot.id, setNumber: $0.offset + 1, weight: weight, reps: $0.element, restSeconds: 90, completedAt: start)
        })
    }

    func pulse(_ now: String, _ sessions: [SessionInfo], slots: [SlotInfo]? = nil) -> TrainingPulse {
        let snap = TrainingSnapshot(days: [push, pull, legs], slots: slots ?? [press, row, squat], sessions: sessions)
        return TrainingPulse(snapshot: snap, now: date(now), calendar: calendar)
    }

    // Week of Mon Dec 14: Push Mon, Pull Wed, Legs Fri.

    @Test func paceFollowsTheSchedule() {
        let pushDone = session(push, "2026-12-14", press, 200, [8, 8, 8])
        #expect(pulse("2026-12-15", [pushDone]).pace == .onPace)
        #expect(pulse("2026-12-17", [pushDone]).pace == .behind)
        #expect(pulse("2026-12-15", [pushDone, session(pull, "2026-12-15", row, 100, [8, 8, 8])]).pace == .ahead)
        let all = [pushDone, session(pull, "2026-12-16", row, 100, [8, 8, 8]), session(legs, "2026-12-18", squat, 200, [5, 5, 5])]
        #expect(pulse("2026-12-18", all).pace == .complete)
    }

    @Test func lineNamesWhatIsOpen() {
        let done = [session(push, "2026-12-14", press, 200, [8, 8, 8]), session(legs, "2026-12-19", squat, 200, [5, 5, 5])]
        let saturday = pulse("2026-12-19", done)
        #expect(saturday.lead == "Good work. Tomorrow is the last chance for Pull.")
        #expect(saturday.facts.contains("Behind schedule by 1: Pull (was due Wednesday)."))
        #expect(saturday.facts.contains("This week: 2 of 3 workouts done, 1 to go, 1 day left to train."))
        // Friday: Legs is today's, Pull is still open.
        #expect(pulse("2026-12-18", [done[0]]).lead == "You're behind. Pull is still open from Wednesday.")
        #expect(pulse("2026-12-15", [done[0]]).lead == "You're on pace. Pull is next, on Wednesday.")
    }

    @Test func weightsAreComparedWithTheTimeBefore() {
        let result = pulse("2026-12-16", [
            session(push, "2026-12-01", press, 190, [8, 8, 8]), session(push, "2026-12-07", press, 195, [8, 8, 8]),
            session(pull, "2026-12-09", row, 110, [8, 8, 8]),
            session(push, "2026-12-14", press, 200, [8, 8, 8]), session(pull, "2026-12-16", row, 100, [10, 10, 9]),
        ])
        #expect(result.facts.contains("Heavier this week than the time before (1 lift): Press 195 to 200 lb."))
        #expect(result.facts.contains("Lighter this week than the time before (1 lift): Row 110 to 100 lb."))
        #expect(result.facts.contains("New best weight: Press 200 lb."))
        #expect(result.details.contains("Row came down to 100 lb."))
        #expect(result.facts.contains("Last week: 2 of 3 done, missed Legs."))
    }

    @Test func repsAndUnfinishedSetsOfTodaysWorkout() {
        let better = pulse("2026-12-14", [session(push, "2026-12-07", press, 200, [8, 7, 6]), session(push, "2026-12-14", press, 200, [9, 8, 8])])
        #expect(better.facts.contains("Press today: 25 reps, up 4 on last time at 200 lb."))
        #expect(better.details.contains("Press went up 4 reps."))
        // One set of three isn't 14 reps lost.
        let short = pulse("2026-12-14", [session(push, "2026-12-07", press, 200, [8, 7, 7]), session(push, "2026-12-14", press, 200, [8])])
        #expect(!short.facts.contains { $0.contains("on last time") })
        #expect(short.facts.contains("Cut short today: Press, 1 of 3 sets."))
    }

    @Test func nothingLoggedYet() {
        let empty = pulse("2026-12-14", [])
        #expect(!empty.hasTraining)
        #expect(empty.line == "Nothing logged yet. Push is a good place to start.")
    }

    @Test func factsHoldStillThroughTheDay() {
        let snap = TrainingSnapshot(days: [push, pull, legs], slots: [press, row, squat], sessions: [
            session(push, "2026-12-07", press, 200, [8, 8, 8]), session(pull, "2026-12-09", row, 100, [8, 8, 8]),
            session(push, "2026-12-14", press, 200, [8, 8, 8]),
        ])
        let morning = TrainingPulse(snapshot: snap, now: date("2026-12-16", hour: 6), calendar: calendar)
        let evening = TrainingPulse(snapshot: snap, now: date("2026-12-16", hour: 21), calendar: calendar)
        #expect(morning == evening)
    }

    // MARK: Claude's line

    @Test func claudesLineHasToMatchTheFacts() {
        let behind = pulse("2026-12-19", [
            session(push, "2026-12-14", press, 200, [8, 8, 8]), session(legs, "2026-12-19", squat, 200, [5, 5, 5]),
        ])
        func accept(_ text: String) -> String? { PulsePrompt.accept(text, pulse: behind) }
        #expect(accept("\"Two of 3 done — Pull is the last one, still open from Wednesday\"")
            == "Two of 3 done, Pull is the last one, still open from Wednesday.")
        #expect(accept("You're behind by one. Pull still fits tomorrow.") != nil)
        // Made-up numbers, digits or words, and days.
        #expect(accept("Press is up 12 lb this week.") == nil)
        #expect(accept("You've done nine workouts.") == nil)
        #expect(accept("Pull is still open from Tuesday.") == nil)
        // The wrong pace.
        #expect(accept("You're right on pace.") == nil)
        #expect(accept(Array(repeating: "word", count: 40).joined(separator: " ")) == nil)
        #expect(accept("  ") == nil)

        let onPace = pulse("2026-12-15", [session(push, "2026-12-14", press, 200, [8, 8, 8])])
        #expect(PulsePrompt.accept("You're falling behind.", pulse: onPace) == nil)
        #expect(PulsePrompt.accept(onPace.line, pulse: onPace) != nil)
    }

    @Test func promptCarriesTheFactsAndRecentLines() {
        let result = pulse("2026-12-15", [session(push, "2026-12-14", press, 200, [8, 8, 8])])
        let message = PulsePrompt.userMessage(pulse: result, title: "Rest Day", recent: ["Old line."])
        #expect(message.contains("Title on screen: Rest Day"))
        #expect(result.facts.allSatisfy { message.contains($0) })
        #expect(message.contains("- Old line."))
    }

    // MARK: Keeping the plan

    @Test func suggestionNeedsEvidence() {
        func suggestion(_ sessions: [SessionInfo], slots: [SlotInfo]? = nil) -> ReviewDraft.Suggestion {
            ReviewPrompt.suggestion(TrainingSnapshot(days: [push, pull, legs], slots: slots ?? [press, row], sessions: sessions))
        }
        #expect(suggestion([session(push, "2026-12-14", press, 200, [9, 8, 8])]).kind == .keep)
        let ready = suggestion([session(push, "2026-12-14", press, 200, [10, 10, 10])])
        #expect(ready.kind == .weight && ready.value == 205)

        // One session under the range is noise, two running isn't.
        let once = session(pull, "2026-12-09", row, 100, [6, 6, 8])
        #expect(suggestion([once]).kind == .keep)
        let twice = [once, session(pull, "2026-12-16", row, 100, [7, 6, 6])]
        #expect(suggestion(twice).value == 95)
        // Already lowered in the plan: nothing more to change.
        var lowered = row
        lowered.hasPlannedWeight = true
        #expect(suggestion(twice, slots: [press, lowered]).kind == .keep)
    }

    @Test func onDeviceReviewCantMakeUpNumbers() {
        let snap = TrainingSnapshot(days: [push, pull, legs], slots: [press], sessions: [session(push, "2026-12-14", press, 200, [9, 8, 8])])
        let message = ReviewPrompt.compactMessage(snapshot: snap, now: date("2026-12-15"), calendar: calendar)
        let draft = ReviewDraft(headline: "Press Up 40%", summary: "You hit 900 lb.", suggestion: ReviewPrompt.suggestion(snap))
        let checked = ReviewPrompt.checked(draft, against: message, snapshot: snap, now: date("2026-12-15"), calendar: calendar)
        #expect(checked.headline == "This Week")
        #expect(checked.summary == "You're on pace. Pull is next, on Wednesday.")
        let fine = ReviewDraft(headline: "On Pace", summary: "Pull is next.", suggestion: draft.suggestion)
        #expect(ReviewPrompt.checked(fine, against: message, snapshot: snap, now: date("2026-12-15"), calendar: calendar) == fine)
    }
}
