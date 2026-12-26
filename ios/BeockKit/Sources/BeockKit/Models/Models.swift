import Foundation
import SwiftData

// Every synced model carries `updatedAt` + `needsSync`. Call `touch()` after any local edit so the
// sync engine pushes it. Deletions are hard deletes locally, recorded as `PendingDeletion` rows.

@Model
public final class Exercise {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var equipmentRaw: String
    /// Weight step in lb (stack pin, +5 lb dumbbells, 10 lb plates...).
    public var increment: Double
    /// Logged weight and reps are per arm / per leg.
    public var perSide: Bool
    /// The lowest setting (lb), for machines that start above zero: with 25 and an increment of 15
    /// the weights are 25, 40, 55... 0 for plates and dumbbells. Defaulted so older stores migrate.
    public var baseWeight: Double = 0
    public var muscleRaw: String
    public var updatedAt: Date
    public var needsSync: Bool

    @Relationship(deleteRule: .nullify, inverse: \PlanSlot.exercise)
    public var slots: [PlanSlot] = []

    public init(
        id: UUID = UUID(), name: String, equipment: Equipment, increment: Double? = nil,
        perSide: Bool = false, muscle: Muscle, baseWeight: Double = 0
    ) {
        self.id = id
        self.name = name
        self.equipmentRaw = equipment.rawValue
        self.increment = increment ?? equipment.defaultIncrement
        self.perSide = perSide
        self.baseWeight = max(0, baseWeight)
        self.muscleRaw = muscle.rawValue
        self.updatedAt = .now
        self.needsSync = true
    }

    public var equipment: Equipment {
        get { Equipment(rawValue: equipmentRaw) ?? .other }
        set { equipmentRaw = newValue.rawValue }
    }

    public var muscle: Muscle {
        get { Muscle(rawValue: muscleRaw) ?? .chest }
        set { muscleRaw = newValue.rawValue }
    }

    public var category: MovementCategory { muscle.category }

    /// The weights this exercise can actually be set to.
    public var weightSteps: WeightSteps { WeightSteps(start: baseWeight, step: increment) }

    public func touch() {
        updatedAt = .now
        needsSync = true
    }
}

@Model
public final class PlanDay {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var order: Int
    /// 1 = Sunday ... 7 = Saturday (Calendar weekday), nil = unscheduled.
    public var weekday: Int?
    /// Minutes after midnight for the calendar event.
    public var minuteOfDay: Int?
    /// EventKit identifier of the recurring calendar event (device-local, not synced).
    public var calendarEventID: String?
    public var updatedAt: Date
    public var needsSync: Bool

    @Relationship(deleteRule: .cascade, inverse: \PlanSlot.day)
    public var slots: [PlanSlot] = []

    public init(id: UUID = UUID(), name: String, order: Int) {
        self.id = id
        self.name = name
        self.order = order
        self.updatedAt = .now
        self.needsSync = true
    }

    /// Active slots in plan order.
    public var activeSlots: [PlanSlot] {
        slots.filter { !$0.archived }.sorted { $0.order < $1.order }
    }

    public var archivedSlots: [PlanSlot] {
        slots.filter(\.archived).sorted { $0.order < $1.order }
    }

    /// Renames the day. False when the new name is blank or the same.
    @discardableResult
    public func rename(to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name else { return false }
        name = trimmed
        touch()
        return true
    }

    public func touch() {
        updatedAt = .now
        needsSync = true
    }
}

/// An exercise placed on a specific day. Weights and history belong here, not to the exercise,
/// because the same exercise can run different rep ranges on different days.
@Model
public final class PlanSlot {
    @Attribute(.unique) public var id: UUID
    public var day: PlanDay?
    public var exercise: Exercise?
    public var order: Int
    public var sets: Int
    public var repMin: Int
    public var repMax: Int
    public var notes: String
    public var restSeconds: Int
    /// Slots sharing a group on the same day are performed as a superset.
    public var supersetGroup: String?
    /// Swapped out of the plan; history is kept.
    public var archived: Bool
    /// Working weight set in the plan editor. Used when it is newer than the latest log.
    public var targetWeight: Double?
    public var targetWeightSetAt: Date?
    public var updatedAt: Date
    public var needsSync: Bool

    @Relationship(deleteRule: .nullify, inverse: \SetLog.slot)
    public var logs: [SetLog] = []

    public init(
        id: UUID = UUID(), day: PlanDay?, exercise: Exercise?, order: Int, sets: Int,
        repMin: Int, repMax: Int, notes: String = "", restSeconds: Int = 90,
        supersetGroup: String? = nil, targetWeight: Double? = nil
    ) {
        self.id = id
        self.day = day
        self.exercise = exercise
        self.order = order
        self.sets = sets
        self.repMin = repMin
        self.repMax = repMax
        self.notes = notes
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
        self.archived = false
        self.targetWeight = targetWeight
        self.targetWeightSetAt = targetWeight == nil ? nil : .now
        self.updatedAt = .now
        self.needsSync = true
    }

    public var displayName: String { exercise?.name ?? "Exercise" }

    public var repRangeLabel: String {
        repMin == repMax ? "\(repMin)" : "\(repMin)–\(repMax)"
    }

    public var targetLabel: String {
        "\(sets) × \(repRangeLabel)\(exercise?.perSide == true ? " /side" : "")"
    }

    public func setTargetWeight(_ weight: Double?) {
        targetWeight = weight
        targetWeightSetAt = weight == nil ? nil : .now
        touch()
    }

    public func touch() {
        updatedAt = .now
        needsSync = true
    }
}

@Model
public final class WorkoutSession {
    @Attribute(.unique) public var id: UUID
    public var day: PlanDay?
    public var startedAt: Date
    public var endedAt: Date?
    /// Encoded `WorkoutLayout`: order and set counts changed during this workout (device-local,
    /// not synced). Nil when it follows the plan.
    public var layoutData: Data?
    public var notes: String
    public var updatedAt: Date
    public var needsSync: Bool

    @Relationship(deleteRule: .cascade, inverse: \SetLog.session)
    public var sets: [SetLog] = []

    public init(id: UUID = UUID(), day: PlanDay?, startedAt: Date = .now) {
        self.id = id
        self.day = day
        self.startedAt = startedAt
        self.notes = ""
        self.updatedAt = .now
        self.needsSync = true
    }

    public var isActive: Bool { endedAt == nil }

    public var orderedSets: [SetLog] {
        sets.sorted { ($0.completedAt, $0.setNumber) < ($1.completedAt, $1.setNumber) }
    }

    public func sets(for slot: PlanSlot) -> [SetLog] {
        sets.filter { $0.slot?.id == slot.id }.sorted { $0.setNumber < $1.setNumber }
    }

    public func touch() {
        updatedAt = .now
        needsSync = true
    }
}

@Model
public final class SetLog {
    @Attribute(.unique) public var id: UUID
    public var session: WorkoutSession?
    public var slot: PlanSlot?
    public var setNumber: Int
    /// lb; per side when the exercise is per-side.
    public var weight: Double
    /// nil for entries imported from the old note, which only tracked weight.
    public var reps: Int?
    /// Rest taken before this set, measured from the previous completed set.
    public var restSeconds: Int?
    public var completedAt: Date
    public var updatedAt: Date
    public var needsSync: Bool

    public init(
        id: UUID = UUID(), session: WorkoutSession?, slot: PlanSlot?, setNumber: Int,
        weight: Double, reps: Int?, restSeconds: Int? = nil, completedAt: Date = .now
    ) {
        self.id = id
        self.session = session
        self.slot = slot
        self.setNumber = setNumber
        self.weight = weight
        self.reps = reps
        self.restSeconds = restSeconds
        self.completedAt = completedAt
        self.updatedAt = .now
        self.needsSync = true
    }

    public func touch() {
        updatedAt = .now
        needsSync = true
    }
}

/// One value per metric per calendar day, summarized from HealthKit.
@Model
public final class DailyHealth {
    /// "<metric>:<yyyy-MM-dd>"
    @Attribute(.unique) public var key: String
    public var metricRaw: String
    public var day: String
    public var value: Double
    public var updatedAt: Date
    public var needsSync: Bool

    public init(metric: HealthMetric, day: String, value: Double) {
        self.key = "\(metric.rawValue):\(day)"
        self.metricRaw = metric.rawValue
        self.day = day
        self.value = value
        self.updatedAt = .now
        self.needsSync = true
    }

    public var metric: HealthMetric? { HealthMetric(rawValue: metricRaw) }
}

/// Cached AI weekly review (device-local).
@Model
public final class WeeklyReview {
    @Attribute(.unique) public var weekStart: Date
    public var provider: String
    public var json: Data
    public var createdAt: Date

    public init(weekStart: Date, provider: String, json: Data) {
        self.weekStart = weekStart
        self.provider = provider
        self.json = json
        self.createdAt = .now
    }
}

/// A local hard delete waiting to be pushed to the backend as a tombstone.
@Model
public final class PendingDeletion {
    public var kind: String
    public var recordID: String
    public var deletedAt: Date

    public init(kind: SyncKind, recordID: String) {
        self.kind = kind.rawValue
        self.recordID = recordID
        self.deletedAt = .now
    }
}

public enum SyncKind: String, Codable, Sendable, CaseIterable {
    case exercise, planDay, planSlot, session, setLog, healthDaily
}

public enum BeockSchema {
    public static let models: [any PersistentModel.Type] = [
        Exercise.self, PlanDay.self, PlanSlot.self, WorkoutSession.self, SetLog.self,
        DailyHealth.self, WeeklyReview.self, PendingDeletion.self,
    ]

    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: config)
    }
}

extension ModelContext {
    /// Delete a synced record and queue its tombstone.
    public func deleteSynced(_ set: SetLog) {
        insert(PendingDeletion(kind: .setLog, recordID: set.id.uuidString))
        delete(set)
    }

    /// Deletes one set of a workout and numbers the exercise's other sets 1, 2, 3 again, so the next
    /// one logged doesn't repeat a number.
    public func deleteAndRenumber(_ set: SetLog) {
        let others = (set.session?.sets ?? [])
            .filter { $0.id != set.id && $0.slot?.id == set.slot?.id }
            .sorted { $0.setNumber < $1.setNumber }
        set.session?.touch()
        deleteSynced(set)
        for (index, other) in others.enumerated() where other.setNumber != index + 1 {
            other.setNumber = index + 1
            other.touch()
        }
    }

    public func deleteSynced(_ session: WorkoutSession) {
        for set in session.sets { insert(PendingDeletion(kind: .setLog, recordID: set.id.uuidString)) }
        insert(PendingDeletion(kind: .session, recordID: session.id.uuidString))
        delete(session)
    }

    public func deleteSynced(_ slot: PlanSlot) {
        insert(PendingDeletion(kind: .planSlot, recordID: slot.id.uuidString))
        delete(slot)
    }

    public func deleteSynced(_ day: PlanDay) {
        for slot in day.slots { insert(PendingDeletion(kind: .planSlot, recordID: slot.id.uuidString)) }
        insert(PendingDeletion(kind: .planDay, recordID: day.id.uuidString))
        delete(day)
    }
}
