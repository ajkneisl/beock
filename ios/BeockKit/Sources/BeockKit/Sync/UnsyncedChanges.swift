import Foundation
import SwiftData

/// What would be lost if the local store were wiped now. Daily Health values don't count: they are
/// read from Health again.
public struct UnsyncedChanges: Sendable, Equatable {
    /// Workouts not on the server, or changed since. Includes an open one with sets logged.
    public var workouts: Int
    /// Plan or exercise edits, or deletions.
    public var hasOther: Bool

    public var isEmpty: Bool { workouts == 0 && !hasOther }

    public init(in context: ModelContext) throws {
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.needsSync }))
            .filter { !$0.isActive || !$0.sets.isEmpty }
        let sets = try context.fetch(FetchDescriptor<SetLog>(predicate: #Predicate { $0.needsSync }))
        workouts = Set(sessions.map(\.id) + sets.compactMap { $0.session?.id }).count
        hasOther = try context.fetchCount(FetchDescriptor<PlanDay>(predicate: #Predicate { $0.needsSync })) > 0
            || context.fetchCount(FetchDescriptor<PlanSlot>(predicate: #Predicate { $0.needsSync })) > 0
            || context.fetchCount(FetchDescriptor<Exercise>(predicate: #Predicate { $0.needsSync })) > 0
            || context.fetchCount(FetchDescriptor<PendingDeletion>()) > 0
    }

    /// "2 workouts haven't synced and will be lost."
    public var warning: String {
        switch workouts {
        case 0: "Some changes haven't synced and will be lost."
        case 1: "1 workout hasn't synced and will be lost."
        default: "\(workouts) workouts haven't synced and will be lost."
        }
    }
}
