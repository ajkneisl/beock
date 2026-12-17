import Foundation
import SwiftData
import Testing
@testable import BeockKit

struct ImporterTests {
    func fixture() throws -> String {
        let url = try #require(Bundle.module.url(forResource: "Gym", withExtension: "md", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func parsesPlan() throws {
        let plan = GymNoteImporter.parse(try fixture())
        #expect(plan.days.map(\.name) == ["Push", "Pull", "Legs", "Upper (mixed)", "Arms, Shoulders & Legs"])
        #expect(plan.days.map(\.slots.count) == [6, 6, 3, 5, 7])

        let chest = plan.days[0].slots[0]
        #expect(chest.exerciseName == "Chest press (machine)")
        #expect(chest.sets == 4 && chest.repMin == 6 && chest.repMax == 10)
        #expect(chest.weight == 205)
        #expect(chest.restSeconds == 120)

        let fly = plan.days[0].slots[3]
        #expect(fly.perSide && fly.weight == 15)

        let singleArm = plan.days[1].slots[2]
        #expect(singleArm.repMin == 10 && singleArm.repMax == 10 && singleArm.perSide)

        let split = plan.days[2].slots[2]
        #expect(split.perSide)

        let curl = plan.days[4].slots[2]
        #expect(curl.supersetWith == 4)
    }

    @Test func parsesHistory() throws {
        let plan = GymNoteImporter.parse(try fixture())
        #expect(plan.history.count == 24)
        let facePull = try #require(plan.history.first { $0.exerciseName == "Cable face pull" })
        #expect(facePull.sets == 3 && facePull.reps == 12 && facePull.weight == 40)
        #expect(plan.history[0].reps == nil)
    }

    @Test func classifiesExercises() {
        #expect(GymNoteImporter.classify("Cable reverse fly (rear delt)").muscle == .rearDelts)
        #expect(GymNoteImporter.classify("Cable fly (mid height)").muscle == .chest)
        #expect(GymNoteImporter.classify("Calf press (on leg press)").muscle == .calves)
        #expect(GymNoteImporter.classify("Leg press").equipment == .plateLoaded)
        #expect(GymNoteImporter.classify("Incline DB curl") == .init(equipment: .dumbbell, muscle: .biceps))
        #expect(GymNoteImporter.classify("Lat pulldown (wide / overhand)") == .init(equipment: .cable, muscle: .back))
        #expect(GymNoteImporter.classify("Overhead cable triceps ext.").muscle == .triceps)
        #expect(GymNoteImporter.classify("Seated DB shoulder press") == .init(equipment: .dumbbell, muscle: .shoulders))
        #expect(GymNoteImporter.classify("DB Romanian deadlift").muscle == .hamstrings)
    }

    @Test func importsIntoSwiftData() throws {
        let container = try BeockSchema.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let summary = try GymNoteImporter.importPlan(GymNoteImporter.parse(try fixture()), into: context)
        #expect(summary.days == 5)
        #expect(summary.slots == 27)

        let days = try context.fetch(FetchDescriptor<PlanDay>(sortBy: [SortDescriptor(\.order)]))
        // Same exercise on two days stays one Exercise but two slots with their own history.
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let incline = try #require(exercises.first { $0.name == "Incline chest press (machine)" })
        #expect(incline.slots.count == 2)
        let day1Incline = try #require(days[0].activeSlots.first { $0.displayName == incline.name })
        let day4Incline = try #require(days[3].activeSlots.first { $0.displayName == incline.name })
        #expect(day1Incline.repMax == 12 && day4Incline.repMax == 8)
        #expect(day1Incline.logs.map(\.weight).sorted() == [115, 145])
        #expect(day4Incline.logs.map(\.weight) == [130])
        // Plan weight (150) is newer than the 130 lb history row.
        #expect(day4Incline.currentWeight == 150)

        // Supersets on day 5 get two groups.
        let groups = Set(days[4].activeSlots.compactMap(\.supersetGroup))
        #expect(groups == ["A", "B"])

        // Face pull history was logged with reps; prefill follows it.
        let facePull = try #require(days[1].activeSlots.first { $0.displayName == "Cable face pull" })
        #expect(facePull.logs.count == 3)
        #expect(facePull.advice().kind == .hold)
        // 3 × 15 target, did 12s: hold at 40.
        #expect(facePull.advice().prefill.first == SetPrefill(weight: 40, reps: 12))

        // Same-day rows share a session.
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        #expect(sessions.count == 7)
    }
}
