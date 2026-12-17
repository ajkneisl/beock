import Foundation
import Testing
@testable import BeockKit

struct ProgressionTests {
    let target = ProgressionTarget(sets: 3, repMin: 8, repMax: 12, increment: 5)

    @Test func increasesWhenEverySetHitsTop() {
        let last = Array(repeating: LoggedSet(weight: 100, reps: 12), count: 3)
        let advice = Progression.advise(target, lastSession: last, currentWeight: 100)
        #expect(advice.kind == .increase(from: 100, to: 105))
        #expect(advice.prefill == Array(repeating: SetPrefill(weight: 105, reps: 8), count: 3))
    }

    @Test func holdsWhenOneSetMissesTop() {
        let last = [LoggedSet(weight: 100, reps: 12), LoggedSet(weight: 100, reps: 11), LoggedSet(weight: 100, reps: 10)]
        let advice = Progression.advise(target, lastSession: last, currentWeight: 100)
        #expect(advice.kind == .hold)
        #expect(advice.prefill.map(\.reps) == [12, 11, 10])
        #expect(advice.prefill.allSatisfy { $0.weight == 100 })
    }

    @Test func holdsWhenFewerSetsThanTarget() {
        let last = Array(repeating: LoggedSet(weight: 100, reps: 12), count: 2)
        #expect(!Progression.allSetsHitTop(target, lastSession: last))
    }

    @Test func importedWeightOnlyHistoryPrefillsBottomOfRange() {
        let advice = Progression.advise(target, lastSession: [LoggedSet(weight: 115, reps: nil)], currentWeight: 115)
        #expect(advice.kind == .repsUnknown)
        #expect(advice.prefill.first == SetPrefill(weight: 115, reps: 8))
    }

    @Test func newerPlanWeightWins() {
        let old = Date(timeIntervalSince1970: 1_000)
        let new = Date(timeIntervalSince1970: 2_000)
        #expect(Progression.currentWeight(latestLog: (130, old), target: (150, new)) == 150)
        #expect(Progression.currentWeight(latestLog: (155, new), target: (150, old)) == 155)
        // Plan bumped past what was lifted: reset reps to the bottom at the new weight.
        let last = Array(repeating: LoggedSet(weight: 130, reps: 7), count: 3)
        let advice = Progression.advise(target, lastSession: last, currentWeight: 150)
        #expect(advice.prefill.first == SetPrefill(weight: 150, reps: 8))
    }

    @Test func firstTimeHasNoWeight() {
        let advice = Progression.advise(target, lastSession: [], currentWeight: nil)
        #expect(advice.kind == .firstTime)
        #expect(advice.prefill.count == 3)
        #expect(advice.prefill.first?.weight == nil)
    }
}
