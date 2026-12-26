import Foundation
import SwiftData
import Testing
@testable import BeockKit

@MainActor
struct ReviewDraftTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let push = PlanDay(name: "Push", order: 1)
    let legs = PlanDay(name: "Legs", order: 2)
    let press: PlanSlot

    /// Chest press hit 3×10 at 205 yesterday; legs never trained.
    init() throws {
        container = try BeockSchema.makeContainer(inMemory: true)
        let context = container.mainContext
        push.weekday = 2
        context.insert(push)
        context.insert(legs)
        let chest = Exercise(name: "Chest press", equipment: .machine, muscle: .chest)
        let squat = Exercise(name: "Squat", equipment: .barbell, muscle: .quads)
        context.insert(chest)
        context.insert(squat)
        press = PlanSlot(day: push, exercise: chest, order: 1, sets: 3, repMin: 8, repMax: 10)
        context.insert(press)
        context.insert(PlanSlot(day: legs, exercise: squat, order: 1, sets: 3, repMin: 5, repMax: 8))
        let yesterday = Date.now.addingTimeInterval(-86400)
        let session = WorkoutSession(day: push, startedAt: yesterday)
        session.endedAt = yesterday.addingTimeInterval(3600)
        context.insert(session)
        for n in 1...3 {
            context.insert(SetLog(session: session, slot: press, setNumber: n, weight: 205, reps: 10,
                                  completedAt: yesterday.addingTimeInterval(Double(n) * 60)))
        }
        try context.save()
    }

    func resolve(_ s: ReviewDraft.Suggestion) throws -> WeeklyReviewContent.Change {
        try #require(try ReviewDraft(headline: "H", summary: "S.", suggestion: s).resolved(in: context).changes.first)
    }

    @Test func weightButtonSetsExactlyThatWeight() throws {
        let change = try resolve(.init(kind: .weight, exercise: "chest press", day: "Push", value: 210, reason: "Hit all reps"))
        #expect(change.action == "205 → 210 lb")
        let plan = try #require(change.planChange)
        #expect(!plan.isApplied(in: context, since: .now))
        #expect(plan.apply(in: context))
        #expect(plan.isApplied(in: context, since: .now))
        // Not 215: the plan's weight is already the increase.
        #expect(press.advice().prefill == Array(repeating: SetPrefill(weight: 210, reps: 8), count: 3))
        #expect(Analytics.progressionReady(try TrainingSnapshot(context: context)).isEmpty)
    }

    @Test func setsRepsAndScheduleApply() throws {
        let sets = try resolve(.init(kind: .sets, exercise: "Chest press", value: 4, reason: "r"))
        #expect(sets.action == "3 → 4 sets")
        sets.planChange?.apply(in: context)
        #expect(press.sets == 4)

        let reps = try resolve(.init(kind: .reps, exercise: "Chest press", value: 6, valueMax: 8, reason: "r"))
        #expect(reps.action == "8-10 → 6-8 reps")
        reps.planChange?.apply(in: context)
        #expect(press.repMin == 6 && press.repMax == 8)

        let move = try resolve(.init(kind: .schedule, day: "Legs", weekday: "Thursday", reason: "r"))
        #expect(move.action == "Move to Thursday")
        move.planChange?.apply(in: context)
        #expect(legs.weekday == 5 && legs.minuteOfDay == 18 * 60)
        #expect(move.planChange?.isApplied(in: context, since: .now) == true)
    }

    @Test func impossibleSuggestionsFallBackToWhatTheLogBacks() throws {
        let bad: [ReviewDraft.Suggestion] = [
            .init(kind: .weight, exercise: "Bench", day: "Push", value: 210, reason: "r"),
            .init(kind: .weight, exercise: "Chest press", value: 500, reason: "r"),
            .init(kind: .weight, exercise: "Chest press", value: 205, reason: "r"),
            .init(kind: .sets, exercise: "Chest press", value: 3, reason: "r"),
            .init(kind: .schedule, day: "Legs", weekday: "Monday", reason: "r"),
            .init(kind: .start, day: "Arms", reason: "r"),
        ]
        for suggestion in bad {
            let change = try resolve(suggestion)
            #expect(change.planChange == .weight(slotID: press.id, from: 205, to: 210))
        }
        // With the increase already in the plan there's nothing left to change.
        press.setTargetWeight(210)
        let kept = try ReviewDraft(headline: "H", summary: "S.", suggestion: bad[0]).resolved(in: context)
        #expect(kept.changes.isEmpty)
        #expect(kept.keep?.isEmpty == false)
    }

    @Test func keepChangesNothing() throws {
        // Even with a lift ready for more weight: the model's call.
        let review = try ReviewDraft(headline: "H", summary: "S.", suggestion: .init(kind: .keep, reason: "Weights just changed"))
            .resolved(in: context)
        #expect(review.changes.isEmpty)
        #expect(review.keep == "Weights just changed.")
        #expect(WeeklyReviewContent.decodeCached(try JSONEncoder().encode(review)) == review)
        #expect(ReviewPrompt.describe(review, from: .now, isApplied: false).hasSuffix("keep the plan as is"))
    }

    @Test func weightChangesHaveToBeEarned() throws {
        func change(_ value: Double) throws -> WeeklyReviewContent.Change? {
            try ReviewDraft(headline: "H", summary: "S.", suggestion: .init(kind: .weight, exercise: "Chest press", value: value, reason: "r"))
                .resolved(in: context).changes.first
        }
        // 9 reps on the last set: neither ready for more nor too heavy.
        press.logs.first { $0.setNumber == 3 }?.reps = 9
        #expect(try change(210) == nil)
        #expect(try change(200) == nil)
        // Short of the range: one step down is fair.
        press.logs.first { $0.setNumber == 3 }?.reps = 5
        #expect(try change(200)?.planChange == .weight(slotID: press.id, from: 205, to: 200))
        #expect(try change(210) == nil)
    }

    @Test func startCountsOnceTheWorkoutIsFinished() throws {
        let since = Date.now
        let plan = try #require(try resolve(.init(kind: .start, day: "Legs", reason: "r")).planChange)
        let session = WorkoutSession(day: legs, startedAt: since.addingTimeInterval(1))
        context.insert(session)
        #expect(!plan.isApplied(in: context, since: since))
        session.endedAt = since.addingTimeInterval(60)
        #expect(plan.isApplied(in: context, since: since))
    }

    @Test func planChangeSurvivesTheCache() throws {
        let content = try ReviewDraft(headline: "H", summary: "S.", suggestion: .init(kind: .start, day: "Legs", reason: "r"))
            .resolved(in: context)
        #expect(WeeklyReviewContent.decodeCached(try JSONEncoder().encode(content)) == content)
    }
}
