import Foundation

extension Calendar {
    /// Gregorian calendar with Monday-first weeks in the device time zone.
    public static var beock: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.timeZone = .current
        return calendar
    }

    public func weekStart(for date: Date) -> Date {
        dateInterval(of: .weekOfYear, for: date)?.start ?? startOfDay(for: date)
    }
}

public enum DayStatus: String, Sendable, Hashable {
    /// `behind`: its weekday has passed, but the week isn't over, so it can still be done.
    /// `skipped`: the week ended without it.
    case done, skipped, behind, upcoming
}

public struct WeekAdherence: Sendable, Hashable, Identifiable {
    public struct Entry: Sendable, Hashable, Identifiable {
        public var dayID: UUID
        public var dayName: String
        public var status: DayStatus
        public var sessionDates: [Date]
        /// The day it's planned for in this week, nil when unscheduled.
        public var scheduled: Date?
        public var id: UUID { dayID }
    }

    public var weekStart: Date
    public var entries: [Entry]
    /// Days still free to train on, today included until something is logged. 0 once the week is over.
    public var daysLeft: Int
    public var id: Date { weekStart }

    public var doneCount: Int { entries.filter { $0.status == .done }.count }
    public var skippedCount: Int { entries.filter { $0.status == .skipped }.count }

    public var skipped: [Entry] { entries.filter { $0.status == .skipped } }
    public var behind: [Entry] { entries.filter { $0.status == .behind } }
    /// Workouts that can still be done this week.
    public var remaining: [Entry] { entries.filter { $0.status == .behind || $0.status == .upcoming } }
    /// More workouts than days left, at one a day: they no longer all fit.
    public var isShortOnDays: Bool { remaining.count > daysLeft }

    /// What to train next: the workout planned for today, then the one furthest behind, then the
    /// soonest, then unscheduled ones in plan order. Nil when the week is done.
    public func next(on date: Date, calendar: Calendar = .beock) -> Entry? {
        remaining.first { $0.scheduled.map { calendar.isDate($0, inSameDayAs: date) } ?? false }
            ?? remaining.min { ($0.scheduled ?? .distantFuture) < ($1.scheduled ?? .distantFuture) }
    }
}

public struct SlotPoint: Sendable, Hashable, Identifiable {
    public var date: Date
    public var topWeight: Double
    /// Best estimated 1RM; nil when no reps were logged that session.
    public var bestE1RM: Double?
    public var totalReps: Int?
    public var setCount: Int
    public var id: Date { date }
}

public struct CategoryTrendPoint: Sendable, Hashable, Identifiable {
    public var weekStart: Date
    public var category: MovementCategory
    /// Average % change in strength vs. each slot's first logged session.
    public var percentChange: Double
    public var id: String { "\(category.rawValue)-\(weekStart.timeIntervalSince1970)" }
}

public struct Nudge: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case skippedDay, staleSlot, imbalance, progressionReady, noSessions }
    public var kind: Kind
    public var title: String
    public var detail: String
    public var id: String { "\(kind.rawValue):\(title)" }

    public var systemImage: String {
        switch kind {
        case .skippedDay: "calendar.badge.exclamationmark"
        case .staleSlot: "clock.badge.questionmark"
        case .imbalance: "scale.3d"
        case .progressionReady: "arrow.up.circle.fill"
        case .noSessions: "figure.strengthtraining.traditional"
        }
    }
}

public enum Analytics {
    // MARK: Adherence

    public static func adherence(
        _ snapshot: TrainingSnapshot, weeks: Int, now: Date = .now, calendar: Calendar = .beock
    ) -> [WeekAdherence] {
        let thisWeek = calendar.weekStart(for: now)
        let today = calendar.startOfDay(for: now)
        // Weeks before the account existed aren't scored: nothing could be logged in them.
        let firstWeek = snapshot.countingSince.map { calendar.weekStart(for: $0) }
        return (0..<weeks).reversed().compactMap { offset in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek),
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start),
                  firstWeek.map({ start >= $0 }) ?? true
            else { return nil }
            let inWeek = snapshot.sessions.filter { $0.startedAt >= start && $0.startedAt < end }
            var daysLeft = 0
            if offset == 0 {
                daysLeft = calendar.dateComponents([.day], from: today, to: end).day ?? 0
                if inWeek.contains(where: { $0.startedAt >= today }) { daysLeft -= 1 }
            }
            let entries = snapshot.days.map { day -> WeekAdherence.Entry in
                let dates = inWeek.filter { $0.dayID == day.id }.map(\.startedAt)
                let scheduled = day.weekday.flatMap { date(of: $0, inWeekStarting: start, calendar: calendar) }
                let status: DayStatus
                if !dates.isEmpty {
                    status = .done
                } else if offset > 0 {
                    status = .skipped
                } else if let scheduled, scheduled < today {
                    status = .behind
                } else {
                    status = .upcoming
                }
                return .init(dayID: day.id, dayName: day.name, status: status, sessionDates: dates, scheduled: scheduled)
            }
            return WeekAdherence(weekStart: start, entries: entries, daysLeft: daysLeft)
        }
    }

    static func date(of weekday: Int, inWeekStarting start: Date, calendar: Calendar) -> Date? {
        (0..<7).lazy
            .compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .first { calendar.component(.weekday, from: $0) == weekday }
    }

    // MARK: Per-slot progress

    public static func series(_ snapshot: TrainingSnapshot, slotID: UUID) -> [SlotPoint] {
        let slot = snapshot.slot(slotID)
        return snapshot.history(for: slotID).map { session, sets in
            let withReps = sets.filter { $0.reps != nil }
            let e1rm = withReps.map { Progression.estimatedOneRepMax(weight: $0.weight, reps: $0.reps!) }.max()
            return SlotPoint(
                date: session.startedAt,
                topWeight: sets.map(\.weight).max() ?? 0,
                bestE1RM: e1rm,
                totalReps: withReps.isEmpty ? nil : withReps.compactMap(\.reps).reduce(0, +),
                setCount: sets.count
            )
        }
        .map { point in
            // Imported weight-only history: estimate with the bottom of the rep range so the
            // strength line stays continuous.
            var point = point
            if point.bestE1RM == nil, let slot {
                point.bestE1RM = Progression.estimatedOneRepMax(weight: point.topWeight, reps: slot.repMin)
            }
            return point
        }
    }

    // MARK: Push vs. pull

    public static func categoryTrend(
        _ snapshot: TrainingSnapshot, weeks: Int, now: Date = .now, calendar: Calendar = .beock
    ) -> [CategoryTrendPoint] {
        let thisWeek = calendar.weekStart(for: now)
        let starts = (0..<weeks).reversed().compactMap {
            calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek)
        }
        let seriesBySlot = Dictionary(uniqueKeysWithValues: snapshot.slots.map { ($0.id, series(snapshot, slotID: $0.id)) })

        var points: [CategoryTrendPoint] = []
        for start in starts {
            guard let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) else { continue }
            var ratios: [MovementCategory: [Double]] = [:]
            for slot in snapshot.slots {
                guard let series = seriesBySlot[slot.id],
                      let base = series.first?.bestE1RM, base > 0,
                      let latest = series.last(where: { $0.date < end })?.bestE1RM
                else { continue }
                ratios[slot.muscle.category, default: []].append(latest / base - 1)
            }
            for (category, values) in ratios where !values.isEmpty {
                let mean = values.reduce(0, +) / Double(values.count)
                points.append(.init(weekStart: start, category: category, percentChange: mean * 100))
            }
        }
        return points
    }

    // MARK: Volume

    public static func setsPerMuscle(
        _ snapshot: TrainingSnapshot, weekStart: Date, calendar: Calendar = .beock
    ) -> [Muscle: Int] {
        guard let end = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) else { return [:] }
        var counts: [Muscle: Int] = [:]
        for session in snapshot.sessions where session.startedAt >= weekStart && session.startedAt < end {
            for set in session.sets {
                guard let slot = snapshot.slot(set.slotID) else { continue }
                counts[slot.muscle, default: 0] += 1
            }
        }
        return counts
    }

    // MARK: Progression

    public static func progressionReady(_ snapshot: TrainingSnapshot) -> [SlotInfo] {
        snapshot.slots.filter { slot in
            guard !slot.archived, !slot.hasPlannedWeight, let last = snapshot.history(for: slot.id).last else { return false }
            return Progression.allSetsHitTop(slot.target, lastSession: last.sets.map { LoggedSet(weight: $0.weight, reps: $0.reps) })
        }
    }

    // MARK: Nudges

    public static func nudges(
        _ snapshot: TrainingSnapshot, now: Date = .now, calendar: Calendar = .beock
    ) -> [Nudge] {
        var result: [Nudge] = []

        if snapshot.sessions.isEmpty {
            result.append(.init(kind: .noSessions, title: "Log your first session", detail: "Pick a day from your plan and tap Start."))
            return result
        }

        // Days skipped in at least 2 of the last 4 completed weeks.
        let history = adherence(snapshot, weeks: 5, now: now, calendar: calendar).dropLast()
        for day in snapshot.days {
            let skipped = history.filter { week in week.entries.first { $0.dayID == day.id }?.status == .skipped }.count
            if skipped >= 2 {
                result.append(.init(
                    kind: .skippedDay,
                    title: "\(day.name) skipped \(skipped) of the last \(history.count) weeks",
                    detail: "Schedule it earlier in the week, or fold its main lifts into another day."
                ))
            }
        }

        // Active slots on days that were trained, but never logged in the last 3 weeks.
        let cutoff = calendar.date(byAdding: .day, value: -21, to: now) ?? now
        for slot in snapshot.slots where !slot.archived {
            let dayTrained = snapshot.sessions.contains { $0.dayID == slot.dayID && $0.startedAt >= cutoff }
            guard dayTrained else { continue }
            let last = snapshot.history(for: slot.id).last?.session.startedAt
            if last == nil || last! < cutoff {
                let when = last.map { "since \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "yet"
                result.append(.init(
                    kind: .staleSlot,
                    title: "\(slot.exerciseName) not logged \(when)",
                    detail: "It's on \(slot.dayName). Log it next time, even a light set."
                ))
            }
        }

        // Push progressing much faster than pull over the last 8 weeks.
        let trend = categoryTrend(snapshot, weeks: 8, now: now, calendar: calendar)
        let latestWeek = trend.map(\.weekStart).max()
        let latest = trend.filter { $0.weekStart == latestWeek }
        if let push = latest.first(where: { $0.category == .push })?.percentChange,
           let pull = latest.first(where: { $0.category == .pull })?.percentChange,
           push - pull >= 10 {
            result.append(.init(
                kind: .imbalance,
                title: "Push is outpacing pull",
                detail: String(format: "Push +%.0f%% vs. pull +%.0f%%. Add a pull set or prioritize rows.", push, pull)
            ))
        }

        let ready = progressionReady(snapshot)
        if !ready.isEmpty {
            result.append(.init(
                kind: .progressionReady,
                title: "\(ready.count) lift\(ready.count == 1 ? "" : "s") ready to go up",
                detail: ready.prefix(3).map(\.exerciseName).joined(separator: ", ")
            ))
        }
        return result
    }
}
