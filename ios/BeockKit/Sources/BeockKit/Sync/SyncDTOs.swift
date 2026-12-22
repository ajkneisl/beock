import Foundation

// Wire format shared with the Cloudflare Worker (server/src/schema.ts). Timestamps are epoch ms.

public struct ExerciseDTO: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var equipment: String
    public var increment: Double
    public var perSide: Bool
    /// Lowest machine setting; absent from older servers and clients (meaning 0).
    public var baseWeight: Double?
    public var muscle: String
    public var category: String
    public var updatedAt: Int64
}

public struct PlanDayDTO: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var order: Int
    public var weekday: Int?
    public var minuteOfDay: Int?
    public var updatedAt: Int64
}

public struct PlanSlotDTO: Codable, Sendable, Equatable {
    public var id: String
    public var dayId: String?
    public var exerciseId: String?
    public var order: Int
    public var sets: Int
    public var repMin: Int
    public var repMax: Int
    public var notes: String
    public var restSeconds: Int
    public var supersetGroup: String?
    public var archived: Bool
    public var targetWeight: Double?
    public var targetWeightSetAt: Int64?
    public var updatedAt: Int64
}

public struct SessionDTO: Codable, Sendable, Equatable {
    public var id: String
    public var dayId: String?
    public var startedAt: Int64
    public var endedAt: Int64?
    public var notes: String
    public var updatedAt: Int64
}

public struct SetLogDTO: Codable, Sendable, Equatable {
    public var id: String
    public var sessionId: String?
    public var slotId: String?
    public var setNumber: Int
    public var weight: Double
    public var reps: Int?
    public var restSeconds: Int?
    public var completedAt: Int64
    public var updatedAt: Int64
}

public struct HealthDailyDTO: Codable, Sendable, Equatable {
    public var id: String
    public var metric: String
    public var day: String
    public var value: Double
    public var updatedAt: Int64
}

public struct DeletionDTO: Codable, Sendable, Equatable {
    public var kind: String
    public var id: String
    public var deletedAt: Int64
}

public struct ChangeSet: Codable, Sendable, Equatable {
    public var exercises: [ExerciseDTO] = []
    public var planDays: [PlanDayDTO] = []
    public var planSlots: [PlanSlotDTO] = []
    public var sessions: [SessionDTO] = []
    public var setLogs: [SetLogDTO] = []
    public var healthDaily: [HealthDailyDTO] = []
    public var deletions: [DeletionDTO] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case exercises, planDays, planSlots, sessions, setLogs, healthDaily, deletions
    }

    /// The server leaves out tables with no changes, so a missing key means an empty list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exercises = try c.decodeIfPresent([ExerciseDTO].self, forKey: .exercises) ?? []
        planDays = try c.decodeIfPresent([PlanDayDTO].self, forKey: .planDays) ?? []
        planSlots = try c.decodeIfPresent([PlanSlotDTO].self, forKey: .planSlots) ?? []
        sessions = try c.decodeIfPresent([SessionDTO].self, forKey: .sessions) ?? []
        setLogs = try c.decodeIfPresent([SetLogDTO].self, forKey: .setLogs) ?? []
        healthDaily = try c.decodeIfPresent([HealthDailyDTO].self, forKey: .healthDaily) ?? []
        deletions = try c.decodeIfPresent([DeletionDTO].self, forKey: .deletions) ?? []
    }

    public var isEmpty: Bool {
        exercises.isEmpty && planDays.isEmpty && planSlots.isEmpty && sessions.isEmpty
            && setLogs.isEmpty && healthDaily.isEmpty && deletions.isEmpty
    }

    /// Adds a later page of changes.
    mutating func append(_ later: ChangeSet) {
        exercises += later.exercises
        planDays += later.planDays
        planSlots += later.planSlots
        sessions += later.sessions
        setLogs += later.setLogs
        healthDaily += later.healthDaily
        deletions += later.deletions
    }
}

public struct PullResponse: Codable, Sendable {
    public var changes: ChangeSet
    public var cursor: Int64
    public var hasMore: Bool
}

public struct PushResponse: Codable, Sendable {
    public var accepted: Int
    public var cursor: Int64
}

extension Date {
    public var epochMillis: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
    public init(epochMillis: Int64) { self.init(timeIntervalSince1970: Double(epochMillis) / 1000) }
}

extension Exercise {
    public var dto: ExerciseDTO {
        .init(id: id.uuidString, name: name, equipment: equipmentRaw, increment: increment, perSide: perSide,
              baseWeight: baseWeight, muscle: muscleRaw, category: category.rawValue, updatedAt: updatedAt.epochMillis)
    }
}

extension PlanDay {
    public var dto: PlanDayDTO {
        .init(id: id.uuidString, name: name, order: order, weekday: weekday, minuteOfDay: minuteOfDay,
              updatedAt: updatedAt.epochMillis)
    }
}

extension PlanSlot {
    public var dto: PlanSlotDTO {
        .init(id: id.uuidString, dayId: day?.id.uuidString, exerciseId: exercise?.id.uuidString, order: order,
              sets: sets, repMin: repMin, repMax: repMax, notes: notes, restSeconds: restSeconds,
              supersetGroup: supersetGroup, archived: archived, targetWeight: targetWeight,
              targetWeightSetAt: targetWeightSetAt?.epochMillis, updatedAt: updatedAt.epochMillis)
    }
}

extension WorkoutSession {
    public var dto: SessionDTO {
        .init(id: id.uuidString, dayId: day?.id.uuidString, startedAt: startedAt.epochMillis,
              endedAt: endedAt?.epochMillis, notes: notes, updatedAt: updatedAt.epochMillis)
    }
}

extension SetLog {
    public var dto: SetLogDTO {
        .init(id: id.uuidString, sessionId: session?.id.uuidString, slotId: slot?.id.uuidString,
              setNumber: setNumber, weight: weight, reps: reps, restSeconds: restSeconds,
              completedAt: completedAt.epochMillis, updatedAt: updatedAt.epochMillis)
    }
}

extension DailyHealth {
    public var dto: HealthDailyDTO {
        .init(id: key, metric: metricRaw, day: day, value: value, updatedAt: updatedAt.epochMillis)
    }
}
