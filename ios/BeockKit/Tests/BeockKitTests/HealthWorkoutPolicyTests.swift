import Foundation
import Testing
@testable import BeockKit

struct HealthWorkoutPolicyTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    @Test func normalWorkoutIsKept() throws {
        let window = try #require(HealthWorkoutPolicy.window(
            startedAt: start, endedAt: at(62), setTimes: [at(3), at(30), at(58)], now: at(70)))
        #expect(window.start == start)
        #expect(window.end == at(62))
    }

    @Test func forgottenWorkoutIsTrimmedToTheSets() throws {
        // Started, lifted for an hour, then left open and ended 13 hours later: the 800-minute case.
        let window = try #require(HealthWorkoutPolicy.window(
            startedAt: start, endedAt: at(800), setTimes: [at(5), at(60)], now: at(800)))
        #expect(window.start == start)
        #expect(window.end == at(70))
    }

    @Test func lateFirstSetMovesTheStart() throws {
        let window = try #require(HealthWorkoutPolicy.window(
            startedAt: start, endedAt: at(200), setTimes: [at(150), at(190)], now: at(200)))
        #expect(window.start == at(140))
    }

    @Test func noSetsWritesNothing() {
        #expect(HealthWorkoutPolicy.window(startedAt: start, endedAt: at(60), setTimes: [], now: at(60)) == nil)
    }

    @Test func overFourHoursWritesNothing() {
        let sets = stride(from: 0.0, through: 300, by: 20).map(at)
        #expect(HealthWorkoutPolicy.window(startedAt: start, endedAt: at(300), setTimes: sets, now: at(300)) == nil)
    }

    @Test func neverEndsInTheFuture() throws {
        let window = try #require(HealthWorkoutPolicy.window(
            startedAt: start, endedAt: at(90), setTimes: [at(5), at(40)], now: at(45)))
        #expect(window.end == at(45))
    }

    @Test func idleWorkoutIsAbandoned() {
        #expect(HealthWorkoutPolicy.isAbandoned(startedAt: start, setTimes: [at(10)], now: at(71)))
        #expect(!HealthWorkoutPolicy.isAbandoned(startedAt: start, setTimes: [at(10)], now: at(69)))
        #expect(HealthWorkoutPolicy.isAbandoned(startedAt: start, setTimes: [], now: at(61)))
    }
}
