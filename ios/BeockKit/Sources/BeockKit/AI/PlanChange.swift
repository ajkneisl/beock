import Foundation
import SwiftData

/// A change to the plan that a review suggests and the app can carry out with one tap.
public enum PlanChange: Codable, Sendable, Hashable {
    case weight(slotID: UUID, from: Double?, to: Double)
    case sets(slotID: UUID, to: Int)
    case reps(slotID: UUID, min: Int, max: Int)
    /// Calendar weekday, 1 = Sunday.
    case schedule(dayID: UUID, weekday: Int)
    /// Train this day: starts the workout.
    case start(dayID: UUID)

    /// Makes the change in the plan. Starting a workout is up to the app. False when the exercise
    /// or day is gone from the plan.
    @discardableResult
    public func apply(in context: ModelContext) -> Bool {
        switch self {
        case let .weight(slotID, _, to):
            guard let slot = context.activeSlot(slotID) else { return false }
            slot.setTargetWeight(to)
        case let .sets(slotID, to):
            guard let slot = context.activeSlot(slotID) else { return false }
            slot.sets = to
            slot.touch()
        case let .reps(slotID, min, max):
            guard let slot = context.activeSlot(slotID) else { return false }
            slot.repMin = min
            slot.repMax = max
            slot.touch()
        case let .schedule(dayID, weekday):
            guard let day = context.planDay(dayID) else { return false }
            day.weekday = weekday
            // The same default time as the Schedule screen.
            if day.minuteOfDay == nil { day.minuteOfDay = 18 * 60 }
            day.touch()
        case .start:
            return false
        }
        return true
    }

    /// Whether the exercise or day it is about is still in the plan.
    public func isAvailable(in context: ModelContext) -> Bool {
        switch self {
        case let .weight(id, _, _), let .sets(id, _), let .reps(id, _, _): context.activeSlot(id) != nil
        case let .schedule(id, _), let .start(id): context.planDay(id) != nil
        }
    }

    /// Whether the plan already has it, by this button or otherwise. `since`: when it was suggested.
    public func isApplied(in context: ModelContext, since: Date) -> Bool {
        switch self {
        case let .weight(slotID, from, to):
            guard let current = context.activeSlot(slotID)?.currentWeight else { return false }
            // Going past the suggestion counts too.
            guard let from else { return current == to }
            return to > from ? current >= to : current <= to
        case let .sets(slotID, to):
            return context.activeSlot(slotID)?.sets == to
        case let .reps(slotID, min, max):
            let slot = context.activeSlot(slotID)
            return slot?.repMin == min && slot?.repMax == max
        case let .schedule(dayID, weekday):
            return context.planDay(dayID)?.weekday == weekday
        case let .start(dayID):
            let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>(
                predicate: #Predicate { $0.startedAt >= since }))) ?? []
            return sessions.contains { $0.day?.id == dayID && !$0.isActive }
        }
    }
}

extension ModelContext {
    fileprivate func activeSlot(_ id: UUID) -> PlanSlot? {
        let slot = try? fetch(FetchDescriptor<PlanSlot>(predicate: #Predicate { $0.id == id })).first
        return slot?.archived == false ? slot : nil
    }

    public func planDay(_ id: UUID) -> PlanDay? {
        try? fetch(FetchDescriptor<PlanDay>(predicate: #Predicate { $0.id == id })).first
    }
}
