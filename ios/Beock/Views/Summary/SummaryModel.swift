import BeockKit
import Foundation
import SwiftData

/// Everything the Summary feed shows about training, computed once per data change (not in `body`).
struct TrainingSummary {
    struct NextLift: Identifiable {
        var id: UUID
        var name: String
        var weight: Double?
        var sets: Int
        var isIncrease: Bool
    }

    struct Lift: Identifiable {
        var id: UUID
        var name: String
        var current: Double
        /// Top-weight change since four weeks ago.
        var change: Double?
        var points: [(Date, Double)]
    }

    struct ReadyLift {
        var name: String
        var increment: Double
    }

    var hasPlan = false
    var hasSessions = false
    /// Where the week and the lifts stand, for the line under the title.
    var pulse: TrainingPulse?

    // Next workout
    var nextDayID: UUID?
    var nextIsToday = false
    /// Its day has passed this week, and nothing else is planned for today.
    var nextIsBehind = false
    var nextLifts: [NextLift] = []
    var nextReady: ReadyLift?

    // This week
    var week: WeekAdherence?
    /// Nil until something was logged before this week.
    var lastWeek: WeekAdherence?
    var doneToday: String?
    /// Calendar weekday of the next workout when it isn't today (for "Rest Day, next Thu").
    var nextWeekday: Int?
    var setsThisWeek = 0
    var plannedSets = 0

    // Strength
    var lifts: [Lift] = []

    var plannedSessions: Int { week?.entries.count ?? 0 }
    var doneSessions: Int { week?.doneCount ?? 0 }
}

extension TrainingSummary {
    @MainActor
    static func build(days: [PlanDay], context: ModelContext, now: Date = .now) -> TrainingSummary {
        var out = TrainingSummary()
        out.hasPlan = !days.isEmpty
        guard let snapshot = try? TrainingSnapshot(context: context, countingSince: AuthService.countingSince) else { return out }
        let calendar = Calendar.beock
        out.hasSessions = !snapshot.sessions.isEmpty
        out.pulse = TrainingPulse(snapshot: snapshot, now: now, calendar: calendar)

        // MARK: Week
        let weekStart = calendar.weekStart(for: now)
        let today = calendar.startOfDay(for: now)
        let weeks = Analytics.adherence(snapshot, weeks: 2, now: now, calendar: calendar)
        out.week = weeks.last
        if weeks.count > 1, snapshot.sessions.contains(where: { $0.startedAt < weekStart }) {
            out.lastWeek = weeks.first
        }

        let thisWeek = snapshot.sessions.filter { $0.startedAt >= weekStart }
        out.setsThisWeek = thisWeek.reduce(0) { $0 + $1.sets.count }
        out.plannedSets = snapshot.slots.filter { !$0.archived && $0.dayID != nil }.reduce(0) { $0 + $1.sets }

        let finishedToday = snapshot.sessions.filter { $0.startedAt >= today && $0.endedAt != nil }
        let doneTodayIDs = Set(finishedToday.compactMap(\.dayID))
        out.doneToday = snapshot.days.first { doneTodayIDs.contains($0.id) }?.name

        // MARK: Next day
        let upNext = out.week?.next(on: now, calendar: calendar)
        let next = days.first { $0.id == upNext?.dayID } ?? days.first
        out.nextIsToday = upNext?.scheduled.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        out.nextIsBehind = upNext?.status == .behind
        if let next {
            out.nextDayID = next.id
            if !out.nextIsToday { out.nextWeekday = next.weekday }
            let slots = next.activeSlots
            out.nextLifts = slots.map { slot in
                let advice = slot.advice()
                if case let .increase(from, to) = advice.kind, out.nextReady == nil {
                    out.nextReady = ReadyLift(name: slot.displayName, increment: to - from)
                }
                return NextLift(
                    id: slot.id, name: slot.displayName, weight: advice.prefill.first?.weight,
                    sets: slot.sets, isIncrease: advice.isIncrease
                )
            }
        }

        // MARK: Strength
        let fourWeeksAgo = calendar.date(byAdding: .day, value: -28, to: now) ?? now
        let eightWeeksAgo = calendar.date(byAdding: .day, value: -56, to: now) ?? now
        var best: [String: (slot: SlotInfo, series: [SlotPoint], recent: Int)] = [:]
        for slot in snapshot.slots where !slot.archived {
            let series = Analytics.series(snapshot, slotID: slot.id)
            guard !series.isEmpty else { continue }
            let recent = series.filter { $0.date >= eightWeeksAgo }.count
            let key = slot.exerciseName.lowercased()
            if let existing = best[key], existing.recent >= recent { continue }
            best[key] = (slot, series, recent)
        }
        out.lifts = best.values
            .filter { $0.recent > 0 }
            .sorted { ($0.recent, $0.series.last?.topWeight ?? 0) > ($1.recent, $1.series.last?.topWeight ?? 0) }
            .prefix(3)
            .compactMap { entry in
                guard let latest = entry.series.last else { return nil }
                let base = entry.series.last { $0.date <= fourWeeksAgo } ?? entry.series.first
                let change = base.map { latest.topWeight - $0.topWeight }
                return Lift(
                    id: entry.slot.id, name: entry.slot.exerciseName, current: latest.topWeight,
                    change: entry.series.count > 1 ? change : nil,
                    points: entry.series.suffix(12).map { ($0.date, $0.topWeight) }
                )
            }
        return out
    }
}

// MARK: - Today

extension TrainingSummary {
    enum DayAction { case start, resume }

    /// The top of Summary: today's workout in a few words, one line on where things stand, and what
    /// to tap. `PulseService` has Claude's version of the line.
    func today(nextDayName: String?, active: WorkoutSession?) -> (title: String, detail: String, action: DayAction?) {
        if let active {
            let minutes = max(0, Int(Date.now.timeIntervalSince(active.startedAt) / 60))
            let sets = active.sets.count
            let planned = active.day?.activeSlots.reduce(0) { $0 + $1.sets } ?? 0
            let detail = if sets == 0 { "Nothing logged yet, \(minutes) min in." }
                else if sets < planned { "\(sets) of \(planned) sets done, \(minutes) min in." }
                else { "\(sets) sets done, \(minutes) min in." }
            return ("\(active.day?.name ?? "Workout") in Progress", detail, .resume)
        }
        guard hasPlan else { return ("Welcome to Beock", "Add your first day in Train to get started.", nil) }
        let line = pulse?.line ?? ""
        if let done = doneToday { return ("\(done) Done", line, nil) }
        if nextIsToday, let name = nextDayName {
            return ("\(name) Today", line, .start)
        }
        if nextIsBehind, let name = nextDayName {
            return ("Catch Up: \(name)", line, .start)
        }
        if nextWeekday != nil { return ("Rest Day", line, .start) }
        return ("Up Next: \(nextDayName ?? "Workout")", line, .start)
    }
}
