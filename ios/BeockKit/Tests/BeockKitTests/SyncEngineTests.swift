import Foundation
import SwiftData
import Testing
@testable import BeockKit

/// Answers SyncEngine's requests in the test process.
private final class StubServer: URLProtocol {
    nonisolated(unsafe) static var respond: (URLRequest) -> Data = { _ in Data() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let data = Self.respond(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
@Suite(.serialized)
struct SyncEngineTests {
    let container: ModelContainer
    let engine: SyncEngine
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try BeockSchema.makeContainer(inMemory: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        engine = SyncEngine(context: container.mainContext,
                            config: SyncConfig(baseURL: URL(string: "https://beock.test")!, token: "t"),
                            session: URLSession(configuration: configuration),
                            defaults: UserDefaults(suiteName: "SyncEngineTests-\(UUID().uuidString)")!)
    }

    /// Rows come in the order they last changed: an exercise edited today is on a later page than the
    /// slots that use it, and a workout with a new note after its sets.
    @Test func linksRowsAcrossPages() async throws {
        let exercise = Exercise(name: "Chest press", equipment: .machine, muscle: .chest)
        let session = WorkoutSession(day: nil, startedAt: .now)
        session.endedAt = .now
        let slot = PlanSlot(day: nil, exercise: exercise, order: 1, sets: 3, repMin: 8, repMax: 10)
        let set = SetLog(session: session, slot: slot, setNumber: 1, weight: 205, reps: 10)
        var first = ChangeSet(), second = ChangeSet()
        first.planSlots = [slot.dto]
        first.setLogs = [set.dto]
        second.exercises = [exercise.dto]
        second.sessions = [session.dto]
        let pages = try [PullResponse(changes: first, cursor: 2, hasMore: true),
                         PullResponse(changes: second, cursor: 4, hasMore: false)].map { try JSONEncoder().encode($0) }
        StubServer.respond = { $0.url!.query() == "since=0" ? pages[0] : pages[1] }

        try await engine.sync()

        let log = try #require(try context.fetch(FetchDescriptor<SetLog>()).first)
        #expect(log.session?.id == session.id)
        #expect(log.slot?.exercise?.name == "Chest press")
        #expect(engine.cursor == 4)
    }

    /// A set corrected while its upload is on the way must be sent again.
    @Test func editsDuringAPushAreKept() async throws {
        let session = WorkoutSession(day: nil, startedAt: .now.addingTimeInterval(-3600))
        session.endedAt = .now
        context.insert(session)
        let set = SetLog(session: session, slot: nil, setNumber: 1, weight: 100, reps: 10)
        set.updatedAt = .now.addingTimeInterval(-60)
        context.insert(set)
        try context.save()

        let pushed = try JSONEncoder().encode(PushResponse(accepted: 2, cursor: 2))
        StubServer.respond = { _ in
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    set.weight = 105
                    set.touch()
                }
            }
            return pushed
        }
        try await engine.push()

        #expect(set.needsSync)
        #expect(!session.needsSync)
    }

    @Test func unsyncedChangesCountsWhatAWipeWouldLose() throws {
        #expect(try UnsyncedChanges(in: context).isEmpty)
        context.insert(DailyHealth(metric: .steps, day: "2026-12-22", value: 1))
        let session = WorkoutSession(day: nil, startedAt: .now)
        context.insert(session)
        // Health is read again, and an open workout without sets is nothing to lose.
        #expect(try UnsyncedChanges(in: context).isEmpty)

        let set = SetLog(session: session, slot: nil, setNumber: 1, weight: 100, reps: 10)
        context.insert(set)
        #expect(try UnsyncedChanges(in: context).workouts == 1)

        session.needsSync = false
        set.needsSync = false
        #expect(try UnsyncedChanges(in: context).isEmpty)
        context.insert(PendingDeletion(kind: .setLog, recordID: "x"))
        #expect(try UnsyncedChanges(in: context).hasOther)
    }

    @Test func deletingASetRenumbersTheRest() throws {
        let session = WorkoutSession(day: nil, startedAt: .now)
        context.insert(session)
        let slot = PlanSlot(day: nil, exercise: nil, order: 1, sets: 3, repMin: 8, repMax: 10)
        context.insert(slot)
        let sets = (1...3).map { SetLog(session: session, slot: slot, setNumber: $0, weight: 100, reps: 10) }
        sets.forEach(context.insert)
        try context.save()

        context.deleteAndRenumber(sets[0])
        try context.save()
        #expect(session.sets(for: slot).map(\.id) == [sets[1].id, sets[2].id])
        #expect(session.sets(for: slot).map(\.setNumber) == [1, 2])
    }
}
