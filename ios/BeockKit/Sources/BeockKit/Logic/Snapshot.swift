import Foundation
import SwiftData

// Plain value copies of the training data. Analytics, the AI review and the watch work on these so
// they stay testable and never touch SwiftData objects off the main actor.

public struct DayInfo: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var order: Int
    public var weekday: Int?

    public init(id: UUID, name: String, order: Int, weekday: Int? = nil) {
        self.id = id
        self.name = name
        self.order = order
        self.weekday = weekday
    }
}

public struct SlotInfo: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var dayID: UUID?
    public var dayName: String
    public var exerciseName: String
    public var muscle: Muscle
    public var order: Int
    public var sets: Int
    public var repMin: Int
    public var repMax: Int
    public var increment: Double
    public var archived: Bool
    /// The next weight is already set in the plan, so the last session no longer calls for one.
    public var hasPlannedWeight: Bool
    /// The working weight: the plan's when it's newer than the last session, else the last one logged.
    public var currentWeight: Double?

    public init(
        id: UUID, dayID: UUID?, dayName: String, exerciseName: String, muscle: Muscle, order: Int,
        sets: Int, repMin: Int, repMax: Int, increment: Double = 5, archived: Bool = false,
        hasPlannedWeight: Bool = false, currentWeight: Double? = nil
    ) {
        self.id = id
        self.dayID = dayID
        self.dayName = dayName
        self.exerciseName = exerciseName
        self.muscle = muscle
        self.order = order
        self.sets = sets
        self.repMin = repMin
        self.repMax = repMax
        self.increment = increment
        self.archived = archived
        self.hasPlannedWeight = hasPlannedWeight
        self.currentWeight = currentWeight
    }

    public var target: ProgressionTarget {
        ProgressionTarget(sets: sets, repMin: repMin, repMax: repMax, increment: increment)
    }
}

public struct SetInfo: Sendable, Hashable {
    public var slotID: UUID?
    public var setNumber: Int
    public var weight: Double
    public var reps: Int?
    public var restSeconds: Int?
    public var completedAt: Date

    public init(slotID: UUID?, setNumber: Int, weight: Double, reps: Int?, restSeconds: Int? = nil, completedAt: Date) {
        self.slotID = slotID
        self.setNumber = setNumber
        self.weight = weight
        self.reps = reps
        self.restSeconds = restSeconds
        self.completedAt = completedAt
    }
}

public struct SessionInfo: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var dayID: UUID?
    public var startedAt: Date
    public var endedAt: Date?
    public var sets: [SetInfo]

    public init(id: UUID, dayID: UUID?, startedAt: Date, endedAt: Date? = nil, sets: [SetInfo]) {
        self.id = id
        self.dayID = dayID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sets = sets
    }
}

public struct TrainingSnapshot: Sendable {
    public var days: [DayInfo]
    public var slots: [SlotInfo]
    public var sessions: [SessionInfo]
    /// When the account was created. Adherence only scores weeks from this one on: before it
    /// nothing could be logged, so those weeks would all look skipped. Older sessions (imported
    /// from the note) still count for strength trends and progression.
    public var countingSince: Date?

    public init(days: [DayInfo], slots: [SlotInfo], sessions: [SessionInfo], countingSince: Date? = nil) {
        self.days = days.sorted { $0.order < $1.order }
        self.slots = slots
        self.sessions = sessions.sorted { $0.startedAt < $1.startedAt }
        self.countingSince = countingSince
    }

    public func slot(_ id: UUID?) -> SlotInfo? {
        guard let id else { return nil }
        return slots.first { $0.id == id }
    }

    /// Sets for one slot grouped by session, oldest first.
    public func history(for slotID: UUID) -> [(session: SessionInfo, sets: [SetInfo])] {
        sessions.compactMap { session in
            let sets = session.sets.filter { $0.slotID == slotID }.sorted { $0.setNumber < $1.setNumber }
            return sets.isEmpty ? nil : (session, sets)
        }
    }
}

extension TrainingSnapshot {
    /// Build a snapshot from the store. `countingSince`: see the property.
    public init(context: ModelContext, countingSince: Date? = nil) throws {
        let days = try context.fetch(FetchDescriptor<PlanDay>(sortBy: [SortDescriptor(\.order)]))
        let slots = try context.fetch(FetchDescriptor<PlanSlot>())
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)]))

        self.init(
            days: days.map { DayInfo(id: $0.id, name: $0.name, order: $0.order, weekday: $0.weekday) },
            slots: slots.map(SlotInfo.init(slot:)),
            sessions: sessions.map { session in
                SessionInfo(
                    id: session.id, dayID: session.day?.id, startedAt: session.startedAt,
                    endedAt: session.endedAt,
                    sets: session.sets.map {
                        SetInfo(
                            slotID: $0.slot?.id, setNumber: $0.setNumber, weight: $0.weight, reps: $0.reps,
                            restSeconds: $0.restSeconds, completedAt: $0.completedAt
                        )
                    }
                )
            },
            countingSince: countingSince
        )
    }
}

extension SlotInfo {
    public init(slot: PlanSlot) {
        self.init(
            id: slot.id, dayID: slot.day?.id, dayName: slot.day?.name ?? "", exerciseName: slot.displayName,
            muscle: slot.exercise?.muscle ?? .chest, order: slot.order, sets: slot.sets, repMin: slot.repMin,
            repMax: slot.repMax, increment: slot.exercise?.increment ?? 5, archived: slot.archived,
            hasPlannedWeight: slot.hasPlannedWeight, currentWeight: slot.currentWeight
        )
    }
}

extension PlanSlot {
    /// Sets from the most recent session that logged this slot.
    public var lastSessionSets: [SetLog] {
        guard let latest = logs.max(by: { $0.completedAt < $1.completedAt }),
              let session = latest.session
        else { return [] }
        return session.sets(for: self)
    }

    public var latestLog: SetLog? {
        logs.max { $0.completedAt < $1.completedAt }
    }

    public var currentWeight: Double? {
        Progression.currentWeight(
            latestLog: latestLog.map { ($0.weight, $0.completedAt) },
            target: targetWeight.flatMap { weight in targetWeightSetAt.map { (weight, $0) } }
        )
    }

    public var progressionTarget: ProgressionTarget {
        ProgressionTarget(sets: sets, repMin: repMin, repMax: repMax, increment: exercise?.increment ?? 5)
    }

    /// What to prefill for the next session, excluding sets logged in `excluding` (the live session).
    public func advice(excluding session: WorkoutSession? = nil) -> ProgressionAdvice {
        let previous = logs.filter { $0.session?.id != session?.id && $0.session != nil }
        let lastSet = previous.max { $0.completedAt < $1.completedAt }
        let lastSession = lastSet?.session.map { s in
            s.sets(for: self).map { LoggedSet(weight: $0.weight, reps: $0.reps) }
        } ?? []
        let weight = Progression.currentWeight(
            latestLog: lastSet.map { ($0.weight, $0.completedAt) },
            target: targetWeight.flatMap { weight in targetWeightSetAt.map { (weight, $0) } }
        )
        return Progression.advise(progressionTarget, lastSession: lastSession, currentWeight: weight,
                                  isPlanned: hasPlannedWeight(after: lastSet?.completedAt, sets: lastSession))
    }

    /// The plan's weight was changed since the last session, to something other than its top weight.
    public var hasPlannedWeight: Bool {
        hasPlannedWeight(after: latestLog?.completedAt,
                         sets: lastSessionSets.map { LoggedSet(weight: $0.weight, reps: $0.reps) })
    }

    private func hasPlannedWeight(after date: Date?, sets: [LoggedSet]) -> Bool {
        guard let targetWeight, let targetWeightSetAt, let date else { return false }
        return targetWeightSetAt > date && targetWeight != sets.map(\.weight).max()
    }
}
