import BeockKit
import Foundation
import SwiftData

/// Whole-store operations used when the signed-in account changes.
@MainActor
enum LocalStore {
    /// Delete every row so the next account never sees this one's data.
    static func wipe(_ context: ModelContext) {
        // Children first so cascade and nullify rules have nothing left to do.
        deleteAll(SetLog.self, in: context)
        deleteAll(WorkoutSession.self, in: context)
        deleteAll(PlanSlot.self, in: context)
        deleteAll(PlanDay.self, in: context)
        deleteAll(Exercise.self, in: context)
        deleteAll(DailyHealth.self, in: context)
        deleteAll(WeeklyReview.self, in: context)
        deleteAll(PendingDeletion.self, in: context)
        try? context.save()
        PulseService.clearCache()
    }

    /// Mark every finished row dirty so the next sync uploads it to the current account.
    static func markAllForSync(_ context: ModelContext) {
        for row in (try? context.fetch(FetchDescriptor<Exercise>())) ?? [] { row.needsSync = true }
        for row in (try? context.fetch(FetchDescriptor<PlanDay>())) ?? [] { row.needsSync = true }
        for row in (try? context.fetch(FetchDescriptor<PlanSlot>())) ?? [] { row.needsSync = true }
        for row in (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [] { row.needsSync = true }
        for row in (try? context.fetch(FetchDescriptor<SetLog>())) ?? [] { row.needsSync = true }
        for row in (try? context.fetch(FetchDescriptor<DailyHealth>())) ?? [] { row.needsSync = true }
        try? context.save()
    }

    private static func deleteAll<T: PersistentModel>(_ type: T.Type, in context: ModelContext) {
        for row in (try? context.fetch(FetchDescriptor<T>())) ?? [] { context.delete(row) }
    }
}
