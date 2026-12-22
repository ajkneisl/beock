import Foundation
import SwiftData

public struct SyncConfig: Sendable, Equatable {
    public var baseURL: URL
    public var token: String

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }
}

public enum SyncError: LocalizedError {
    case http(Int, String)

    public var errorDescription: String? {
        switch self {
        case let .http(code, body): "Server returned \(code): \(body.prefix(200))"
        }
    }
}

/// Local-first sync: push dirty rows and tombstones, then pull everything newer than the cursor.
/// Conflicts resolve last-writer-wins on `updatedAt`.
@MainActor
public final class SyncEngine {
    private let context: ModelContext
    private let config: SyncConfig
    private let session: URLSession
    private let defaults: UserDefaults
    private nonisolated static let cursorKey = "beock.sync.cursor"

    public init(context: ModelContext, config: SyncConfig, session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.context = context
        self.config = config
        self.session = session
        self.defaults = defaults
    }

    public var cursor: Int64 {
        get { Int64(defaults.integer(forKey: Self.cursorKey)) }
        set { defaults.set(Int(newValue), forKey: Self.cursorKey) }
    }

    /// Forget the pull cursor so the next sync pulls everything (new account, sign out).
    nonisolated public static func resetCursor(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cursorKey)
    }

    public func sync() async throws {
        try await push()
        // Pages come in the order rows last changed, so a set can arrive before its workout, or a slot
        // before its exercise. Every page is fetched before any is applied, so those links are found.
        var changes = ChangeSet()
        var next = cursor
        var more = true
        while more {
            let response: PullResponse = try await request("api/sync/pull?since=\(next)", method: "GET")
            changes.append(response.changes)
            next = response.cursor
            more = response.hasMore
        }
        try apply(changes)
        cursor = next
    }

    // MARK: Push

    func push() async throws {
        let exercises = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.needsSync }))
        let days = try context.fetch(FetchDescriptor<PlanDay>(predicate: #Predicate { $0.needsSync }))
        let slots = try context.fetch(FetchDescriptor<PlanSlot>(predicate: #Predicate { $0.needsSync }))
        // An open workout is only sent once it's finished.
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.needsSync }))
            .filter { !$0.isActive }
        let sets = try context.fetch(FetchDescriptor<SetLog>(predicate: #Predicate { $0.needsSync }))
            .filter { $0.session?.isActive == false }
        let health = try context.fetch(FetchDescriptor<DailyHealth>(predicate: #Predicate { $0.needsSync }))
        let deletions = try context.fetch(FetchDescriptor<PendingDeletion>())

        var changes = ChangeSet()
        changes.exercises = exercises.map(\.dto)
        changes.planDays = days.map(\.dto)
        changes.planSlots = slots.map(\.dto)
        changes.sessions = sessions.map(\.dto)
        changes.setLogs = sets.map(\.dto)
        changes.healthDaily = health.map(\.dto)
        changes.deletions = deletions.map { .init(kind: $0.kind, id: $0.recordID, deletedAt: $0.deletedAt.epochMillis) }
        guard !changes.isEmpty else { return }

        let _: PushResponse = try await request("api/sync/push", method: "POST", body: changes)

        // Only clear rows that weren't edited again while the request was in flight.
        func clear<T: PersistentModel>(_ models: [T], _ sent: [Int64], updatedAt: (T) -> Date, mark: (T) -> Void) {
            for (model, stamp) in zip(models, sent) where updatedAt(model).epochMillis == stamp { mark(model) }
        }
        clear(exercises, changes.exercises.map(\.updatedAt), updatedAt: \.updatedAt) { $0.needsSync = false }
        clear(days, changes.planDays.map(\.updatedAt), updatedAt: \.updatedAt) { $0.needsSync = false }
        clear(slots, changes.planSlots.map(\.updatedAt), updatedAt: \.updatedAt) { $0.needsSync = false }
        clear(sessions, changes.sessions.map(\.updatedAt), updatedAt: \.updatedAt) { $0.needsSync = false }
        clear(sets, changes.setLogs.map(\.updatedAt), updatedAt: \.updatedAt) { $0.needsSync = false }
        clear(health, changes.healthDaily.map(\.updatedAt), updatedAt: \.updatedAt) { $0.needsSync = false }
        deletions.forEach(context.delete)
        try context.save()
    }

    // MARK: Pull

    /// Applies remote changes. Local rows with unpushed edits newer than the remote copy win.
    public func apply(_ changes: ChangeSet) throws {
        guard !changes.isEmpty else { return }
        var exercises = try index(Exercise.self, \.id)
        var days = try index(PlanDay.self, \.id)
        var slots = try index(PlanSlot.self, \.id)
        var sessions = try index(WorkoutSession.self, \.id)
        let sets = try index(SetLog.self, \.id)
        let health = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<DailyHealth>()).map { ($0.key, $0) })

        func keepLocal(needsSync: Bool, updatedAt: Date, remote: Int64) -> Bool {
            needsSync && updatedAt.epochMillis > remote
        }

        for dto in changes.exercises {
            guard let id = UUID(uuidString: dto.id) else { continue }
            let isNew = exercises[id] == nil
            let model = exercises[id] ?? {
                let created = Exercise(id: id, name: dto.name, equipment: .other, muscle: .chest)
                context.insert(created)
                exercises[id] = created
                return created
            }()
            if !isNew, keepLocal(needsSync: model.needsSync, updatedAt: model.updatedAt, remote: dto.updatedAt) { continue }
            model.name = dto.name
            model.equipmentRaw = dto.equipment
            model.increment = dto.increment
            model.perSide = dto.perSide
            model.baseWeight = dto.baseWeight ?? 0
            model.muscleRaw = dto.muscle
            model.updatedAt = Date(epochMillis: dto.updatedAt)
            model.needsSync = false
        }

        for dto in changes.planDays {
            guard let id = UUID(uuidString: dto.id) else { continue }
            let isNew = days[id] == nil
            let model = days[id] ?? {
                let created = PlanDay(id: id, name: dto.name, order: dto.order)
                context.insert(created)
                days[id] = created
                return created
            }()
            if !isNew, keepLocal(needsSync: model.needsSync, updatedAt: model.updatedAt, remote: dto.updatedAt) { continue }
            model.name = dto.name
            model.order = dto.order
            model.weekday = dto.weekday
            model.minuteOfDay = dto.minuteOfDay
            model.updatedAt = Date(epochMillis: dto.updatedAt)
            model.needsSync = false
        }

        for dto in changes.planSlots {
            guard let id = UUID(uuidString: dto.id) else { continue }
            let isNew = slots[id] == nil
            let model = slots[id] ?? {
                let created = PlanSlot(id: id, day: nil, exercise: nil, order: dto.order, sets: dto.sets, repMin: dto.repMin, repMax: dto.repMax)
                context.insert(created)
                slots[id] = created
                return created
            }()
            if !isNew, keepLocal(needsSync: model.needsSync, updatedAt: model.updatedAt, remote: dto.updatedAt) { continue }
            model.day = dto.dayId.flatMap(UUID.init(uuidString:)).flatMap { days[$0] }
            model.exercise = dto.exerciseId.flatMap(UUID.init(uuidString:)).flatMap { exercises[$0] }
            model.order = dto.order
            model.sets = dto.sets
            model.repMin = dto.repMin
            model.repMax = dto.repMax
            model.notes = dto.notes
            model.restSeconds = dto.restSeconds
            model.supersetGroup = dto.supersetGroup
            model.archived = dto.archived
            model.targetWeight = dto.targetWeight
            model.targetWeightSetAt = dto.targetWeightSetAt.map(Date.init(epochMillis:))
            model.updatedAt = Date(epochMillis: dto.updatedAt)
            model.needsSync = false
        }

        for dto in changes.sessions {
            guard let id = UUID(uuidString: dto.id) else { continue }
            let isNew = sessions[id] == nil
            let model = sessions[id] ?? {
                let created = WorkoutSession(id: id, day: nil, startedAt: Date(epochMillis: dto.startedAt))
                context.insert(created)
                sessions[id] = created
                return created
            }()
            if !isNew, keepLocal(needsSync: model.needsSync, updatedAt: model.updatedAt, remote: dto.updatedAt) { continue }
            model.day = dto.dayId.flatMap(UUID.init(uuidString:)).flatMap { days[$0] }
            model.startedAt = Date(epochMillis: dto.startedAt)
            model.endedAt = dto.endedAt.map(Date.init(epochMillis:))
            model.notes = dto.notes
            model.updatedAt = Date(epochMillis: dto.updatedAt)
            model.needsSync = false
        }

        for dto in changes.setLogs {
            guard let id = UUID(uuidString: dto.id) else { continue }
            let existing = sets[id]
            if let existing, keepLocal(needsSync: existing.needsSync, updatedAt: existing.updatedAt, remote: dto.updatedAt) { continue }
            let model = existing ?? {
                let created = SetLog(id: id, session: nil, slot: nil, setNumber: dto.setNumber, weight: dto.weight, reps: dto.reps)
                context.insert(created)
                return created
            }()
            model.session = dto.sessionId.flatMap(UUID.init(uuidString:)).flatMap { sessions[$0] }
            model.slot = dto.slotId.flatMap(UUID.init(uuidString:)).flatMap { slots[$0] }
            model.setNumber = dto.setNumber
            model.weight = dto.weight
            model.reps = dto.reps
            model.restSeconds = dto.restSeconds
            model.completedAt = Date(epochMillis: dto.completedAt)
            model.updatedAt = Date(epochMillis: dto.updatedAt)
            model.needsSync = false
        }

        for dto in changes.healthDaily {
            guard let metric = HealthMetric(rawValue: dto.metric) else { continue }
            if let existing = health[dto.id] {
                if keepLocal(needsSync: existing.needsSync, updatedAt: existing.updatedAt, remote: dto.updatedAt) { continue }
                existing.value = dto.value
                existing.updatedAt = Date(epochMillis: dto.updatedAt)
                existing.needsSync = false
            } else {
                let created = DailyHealth(metric: metric, day: dto.day, value: dto.value)
                created.updatedAt = Date(epochMillis: dto.updatedAt)
                created.needsSync = false
                context.insert(created)
            }
        }

        for deletion in changes.deletions {
            guard let kind = SyncKind(rawValue: deletion.kind) else { continue }
            switch kind {
            case .exercise: UUID(uuidString: deletion.id).flatMap { exercises[$0] }.map(context.delete)
            case .planDay: UUID(uuidString: deletion.id).flatMap { days[$0] }.map(context.delete)
            case .planSlot: UUID(uuidString: deletion.id).flatMap { slots[$0] }.map(context.delete)
            case .session: UUID(uuidString: deletion.id).flatMap { sessions[$0] }.map(context.delete)
            case .setLog: UUID(uuidString: deletion.id).flatMap { sets[$0] }.map(context.delete)
            case .healthDaily: health[deletion.id].map(context.delete)
            }
        }
        try context.save()
    }

    private func index<T: PersistentModel>(_ type: T.Type, _ key: KeyPath<T, UUID>) throws -> [UUID: T] {
        let all = try context.fetch(FetchDescriptor<T>())
        return Dictionary(all.map { ($0[keyPath: key], $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: HTTP

    private func request<Response: Decodable>(_ path: String, method: String) async throws -> Response {
        try await send(path, method: method, body: Optional<ChangeSet>.none)
    }

    private func request<Body: Encodable, Response: Decodable>(_ path: String, method: String, body: Body) async throws -> Response {
        try await send(path, method: method, body: body)
    }

    private func send<Body: Encodable, Response: Decodable>(_ path: String, method: String, body: Body?) async throws -> Response {
        guard let url = URL(string: path, relativeTo: config.baseURL) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { request.httpBody = try JSONEncoder().encode(body) }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SyncError.http(status, String(decoding: data, as: UTF8.self)) }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
