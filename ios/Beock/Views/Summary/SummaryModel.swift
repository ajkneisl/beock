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

    // Next workout
    var nextDayID: UUID?
    var nextIsToday = false
    var nextLifts: [NextLift] = []
    var nextExerciseCount = 0
    var nextSetCount = 0
    var nextMinutes = 0
    var nextReady: ReadyLift?

    // This week
    var week: WeekAdherence?
    var doneToday: String?
    var doneTodaySets = 0
    var doneTodayMinutes = 0
    /// Calendar weekday of the next workout when it isn't today (for "Rest Day, next Thu").
    var nextWeekday: Int?
    var setsThisWeek = 0
    var plannedSets = 0
    var volumeThisWeek: Double = 0
    var volumeLastWeek: Double = 0
    var minutesThisWeek = 0
    var sessionsThisWeek = 0

    // Strength
    var lifts: [Lift] = []
    var readyCount = 0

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

        // MARK: Week
        let weekStart = calendar.weekStart(for: now)
        let lastWeekStart = calendar.date(byAdding: .weekOfYear, value: -1, to: weekStart) ?? weekStart
        let today = calendar.startOfDay(for: now)
        out.week = Analytics.adherence(snapshot, weeks: 1, now: now, calendar: calendar).last

        let thisWeek = snapshot.sessions.filter { $0.startedAt >= weekStart }
        let lastWeek = snapshot.sessions.filter { $0.startedAt >= lastWeekStart && $0.startedAt < weekStart }
        out.sessionsThisWeek = thisWeek.count
        out.setsThisWeek = thisWeek.reduce(0) { $0 + $1.sets.count }
        out.volumeThisWeek = volume(thisWeek)
        out.volumeLastWeek = volume(lastWeek)
        out.minutesThisWeek = thisWeek.reduce(0) { total, session in
            guard let end = session.endedAt else { return total }
            return total + max(0, Int(end.timeIntervalSince(session.startedAt) / 60))
        }
        out.plannedSets = snapshot.slots.filter { !$0.archived && $0.dayID != nil }.reduce(0) { $0 + $1.sets }

        let finishedToday = snapshot.sessions.filter { $0.startedAt >= today && $0.endedAt != nil }
        let doneTodayIDs = Set(finishedToday.compactMap(\.dayID))
        out.doneToday = snapshot.days.first { doneTodayIDs.contains($0.id) }?.name
        out.doneTodaySets = finishedToday.reduce(0) { $0 + $1.sets.count }
        out.doneTodayMinutes = finishedToday.reduce(0) { total, session in
            total + max(0, Int((session.endedAt ?? session.startedAt).timeIntervalSince(session.startedAt) / 60))
        }

        // MARK: Next day
        let weekday = calendar.component(.weekday, from: now)
        let doneThisWeek = Set(out.week?.entries.filter { $0.status == .done }.map(\.dayID) ?? [])
        let next: PlanDay?
        if let scheduled = days.first(where: { $0.weekday == weekday }), !doneTodayIDs.contains(scheduled.id) {
            next = scheduled
            out.nextIsToday = true
        } else {
            next = days.first { !doneThisWeek.contains($0.id) } ?? days.first
        }
        if let next {
            out.nextDayID = next.id
            if !out.nextIsToday { out.nextWeekday = next.weekday }
            let slots = next.activeSlots
            out.nextExerciseCount = slots.count
            out.nextSetCount = slots.reduce(0) { $0 + $1.sets }
            // About 45 s per working set plus the planned rest, rounded to 5 minutes.
            let seconds = slots.reduce(0) { $0 + $1.sets * (45 + $1.restSeconds) }
            out.nextMinutes = max(5, Int((Double(seconds) / 60 / 5).rounded()) * 5)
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
        out.readyCount = Analytics.progressionReady(snapshot).count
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
            .prefix(4)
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

    private static func volume(_ sessions: [SessionInfo]) -> Double {
        sessions.reduce(0) { total, session in
            total + session.sets.reduce(0) { $0 + $1.weight * Double($1.reps ?? 0) }
        }
    }
}

// MARK: - Today

extension TrainingSummary {
    enum DayAction { case start, resume }

    /// The top of Summary: today's workout in a few words, one line of facts, and what to tap.
    func today(nextDayName: String?, active: WorkoutSession?) -> (title: String, detail: String, action: DayAction?) {
        if let active {
            let minutes = max(0, Int(Date.now.timeIntervalSince(active.startedAt) / 60))
            return ("\(active.day?.name ?? "Workout") in Progress",
                    "\(active.sets.count) sets · \(minutes) min", .resume)
        }
        guard hasPlan else { return ("Welcome to Beock", "Import your plan in Train to get started.", nil) }
        if let done = doneToday {
            return ("\(done) Done", "\(doneTodaySets) sets in \(doneTodayMinutes) min", nil)
        }
        let plan = "\(nextExerciseCount) exercises · \(nextSetCount) sets · ~\(nextMinutes) min"
        if nextIsToday, let name = nextDayName {
            return ("\(name) Today", plan, .start)
        }
        if let weekday = nextWeekday, let name = nextDayName {
            let day = Calendar.beock.weekdaySymbols[(weekday - 1 + 7) % 7]
            return ("Rest Day", "Next: \(name) on \(day)", .start)
        }
        return ("Up Next: \(nextDayName ?? "Workout")", plan, .start)
    }
}

// MARK: - Health stats

struct MetricStats {
    var latest: (date: Date, value: Double)
    /// Average of the 30 days before the latest value.
    var average: Double?
    var weekAverage: Double?
    var points: [(Date, Double)]
    /// Change from about 30 days ago to the latest value.
    var monthChange: Double?

    init?(_ values: [String: Double]?) {
        guard let values else { return nil }
        let sorted = values.compactMap { key, value in DayKey.date(key).map { ($0, value) } }.sorted { $0.0 < $1.0 }
        guard let last = sorted.last else { return nil }
        latest = (last.0, last.1)
        let calendar = Calendar.beock
        let monthAgo = calendar.date(byAdding: .day, value: -30, to: last.0) ?? last.0
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: last.0) ?? last.0
        let prior = sorted.dropLast().filter { $0.0 >= monthAgo }.map(\.1)
        average = prior.isEmpty ? nil : prior.reduce(0, +) / Double(prior.count)
        let week = sorted.filter { $0.0 > weekAgo }.map(\.1)
        weekAverage = week.isEmpty ? nil : week.reduce(0, +) / Double(week.count)
        points = sorted.filter { $0.0 >= monthAgo }
        if let first = points.first, points.count > 1 { monthChange = last.1 - first.1 }
    }

    var isToday: Bool { Calendar.beock.isDateInToday(latest.date) }

    /// "Today", "Yesterday" or "Dec 12".
    var dayLabel: String {
        let calendar = Calendar.beock
        if calendar.isDateInToday(latest.date) { return "Today" }
        if calendar.isDateInYesterday(latest.date) { return "Yesterday" }
        return latest.date.formatted(.dateTime.month(.abbreviated).day())
    }
}
