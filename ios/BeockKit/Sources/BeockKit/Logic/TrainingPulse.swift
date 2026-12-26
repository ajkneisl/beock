import Foundation

/// Where training stands right now: what's done, what's still open this week, and which lifts are
/// moving. Claude writes the line under the Summary title from `facts`; `line` is the same thing
/// worked out here, for when there is no answer from Claude.
public struct TrainingPulse: Sendable, Hashable {
    public enum Pace: Sendable, Hashable {
        /// Every workout of the week is done.
        case complete
        /// Something was done before its day, and nothing is overdue.
        case ahead
        case onPace
        /// A workout's day has passed without it, or there are more workouts left than days.
        case behind
    }

    public var pace: Pace
    /// Plain sentences with every number the line may use.
    public var facts: [String]
    /// The most important thing right now: "You're behind. Pull is still open from Tuesday."
    public var lead: String
    /// Other things worth a mention, most interesting first.
    public var details: [String]
    public var line: String
    /// False until something is logged: there's nothing for the AI to write about.
    public var hasTraining: Bool

    public init(snapshot: TrainingSnapshot, now: Date = .now, calendar: Calendar = .beock) {
        let weeks = Analytics.adherence(snapshot, weeks: 13, now: now, calendar: calendar)
        let week = weeks.last ?? WeekAdherence(weekStart: calendar.weekStart(for: now), entries: [], daysLeft: 0)
        let lifts = LiftChanges(snapshot: snapshot, since: week.weekStart)
        let today = calendar.startOfDay(for: now)
        let finished = snapshot.sessions.last { $0.startedAt >= today && $0.endedAt != nil }
        let next = week.next(on: now, calendar: calendar)
        let nextIsToday = next?.scheduled.map { calendar.isDate($0, inSameDayAs: now) } ?? false

        hasTraining = !snapshot.sessions.isEmpty
        if week.remaining.isEmpty {
            pace = .complete
        } else if !week.behind.isEmpty || week.isShortOnDays {
            pace = .behind
        } else if week.entries.contains(where: { $0.status == .done && ($0.scheduled ?? .distantPast) > today }) {
            pace = .ahead
        } else {
            pace = .onPace
        }

        func weekday(_ date: Date) -> String { ReviewDraft.weekdays[calendar.component(.weekday, from: date) - 1] }
        /// "Arms (was due Friday)"
        func due(_ entry: WeekAdherence.Entry) -> String {
            entry.scheduled.map { "\(entry.dayName) (was due \(weekday($0)))" } ?? entry.dayName
        }
        let firstDay = snapshot.days.first
        let done = week.doneCount, planned = week.entries.count, left = week.remaining.count

        // MARK: Facts
        var facts = ["Today is \(weekday(now))."]
        if let finished {
            facts.append("Done today: \(Self.describe(finished, in: snapshot)).")
            if let previous = snapshot.sessions.last(where: {
                $0.dayID == finished.dayID && $0.startedAt < finished.startedAt && $0.isTimed
            }) {
                facts.append("The time before: \(Self.describe(previous, in: snapshot)).")
            }
        } else if let next {
            let slots = snapshot.slots.filter { $0.dayID == next.dayID && !$0.archived }
            let size = "\(slots.count) exercises, \(slots.reduce(0) { $0 + $1.sets }) sets"
            if nextIsToday {
                facts.append("Planned for today, not started: \(next.dayName), \(size).")
            } else if next.status == .behind {
                facts.append("Nothing is planned for today, so \(due(next)) can be done today: \(size).")
            } else if let scheduled = next.scheduled {
                facts.append("Rest day. Next workout: \(next.dayName) on \(weekday(scheduled)).")
            } else {
                facts.append("Next workout, any day: \(next.dayName), \(size).")
            }
        } else if let firstDay {
            facts.append("Rest day. Next week starts with \(firstDay.name).")
        }

        if planned > 0 {
            facts.append("This week: \(done) of \(planned) workouts done, \(left) to go, "
                + "\(week.daysLeft) day\(week.daysLeft == 1 ? "" : "s") left to train.")
        }
        switch pace {
        case .complete: facts.append("The week is complete.")
        case .ahead: facts.append("Ahead of schedule: a workout was done before its day.")
        case .onPace: facts.append("On pace: nothing is overdue.")
        case .behind:
            if !week.behind.isEmpty {
                facts.append("Behind schedule by \(week.behind.count): \(week.behind.map(due).joined(separator: "; ")).")
            }
            if week.isShortOnDays { facts.append("There are fewer days left than workouts, so they won't all fit this week.") }
        }

        let past = weeks.dropLast()
        let hasPast = snapshot.sessions.contains { $0.startedAt < week.weekStart }
        let fullWeeks = past.reversed().prefix { !$0.entries.isEmpty && $0.skipped.isEmpty }.count
        if hasPast, let last = past.last {
            let missed = last.skipped.map(\.dayName).joined(separator: ", ")
            facts.append("Last week: \(last.doneCount) of \(last.entries.count) done\(missed.isEmpty ? "" : ", missed \(missed)").")
            if fullWeeks >= 2 { facts.append("The last \(fullWeeks) weeks were all complete.") }

            // The same stretch of last week, so a week in progress isn't held against a whole one.
            if let from = calendar.date(byAdding: .weekOfYear, value: -1, to: week.weekStart),
               // Today counts once it has a workout. Whole days, so this holds still through the day.
               let day = finished == nil ? today : calendar.date(byAdding: .day, value: 1, to: today),
               let to = calendar.date(byAdding: .weekOfYear, value: -1, to: day) {
                let before = snapshot.setCount(from: from, to: to)
                if before > 0 {
                    facts.append("Sets this week: \(snapshot.setCount(from: week.weekStart, to: now)), "
                        + "against \(before) by this point last week.")
                }
            }
        }
        if finished == nil, let last = snapshot.sessions.last {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last.startedAt), to: today).day ?? 0
            if days >= 3 { facts.append("The last workout was \(days) days ago.") }
        }

        func list(_ title: String, _ moves: [LiftChanges.Move]) {
            guard !moves.isEmpty else { return }
            let names = moves.prefix(4).map { "\($0.name) \(ReviewPrompt.format($0.from)) to \(ReviewPrompt.format($0.to)) lb" }
            facts.append("\(title) (\(moves.count) lift\(moves.count == 1 ? "" : "s")): \(names.joined(separator: "; ")).")
        }
        list("Heavier this week than the time before", lifts.raised)
        list("Lighter this week than the time before", lifts.lowered)
        if !lifts.records.isEmpty {
            facts.append("New best weight: " + lifts.records.prefix(3)
                .map { "\($0.name) \(ReviewPrompt.format($0.to)) lb" }.joined(separator: "; ") + ".")
        }

        let reps = finished.map { LiftChanges.reps(in: $0, snapshot: snapshot) } ?? []
        for change in reps.sorted(by: { abs($0.delta) > abs($1.delta) }).prefix(3) {
            facts.append("\(change.name) today: \(change.total) reps, \(change.delta > 0 ? "up" : "down") "
                + "\(abs(change.delta)) on last time at \(ReviewPrompt.format(change.weight)) lb.")
        }
        if let finished {
            for slot in snapshot.slots where slot.dayID == finished.dayID && !slot.archived {
                let count = finished.sets.filter { $0.slotID == slot.id }.count
                if count < slot.sets { facts.append("Cut short today: \(slot.exerciseName), \(count) of \(slot.sets) sets.") }
            }
        }

        // What's coming: the next workout, or the one just done when the week is over.
        let focus = next?.dayID ?? finished?.dayID ?? firstDay?.id
        let ready = ReviewPrompt.readyToIncrease(snapshot, dayID: focus)
        if !ready.isEmpty {
            facts.append("Ready for more weight next time: "
                + ready.prefix(3).map { "\($0.name) at \(ReviewPrompt.format($0.to)) lb" }.joined(separator: "; ") + ".")
        }
        let closest = LiftChanges.closest(snapshot, dayID: focus)
        if let closest {
            facts.append("Closest to going up: \(closest.name), \(closest.reps) more rep\(closest.reps == 1 ? "" : "s") "
                + "for \(ReviewPrompt.format(closest.weight)) lb.")
        }
        self.facts = facts

        // MARK: Line
        // Changes with the day and the week's progress, so it doesn't flicker while the app is open.
        let seed = (calendar.ordinality(of: .day, in: .year, for: now) ?? 0) + done
        func pick(_ options: [String]) -> String { options.isEmpty ? "" : options[seed % options.count] }

        guard hasTraining else {
            lead = next.map { "Nothing logged yet. \($0.dayName) is a good place to start." } ?? "Nothing logged yet."
            details = []
            line = lead
            return
        }

        let open = week.behind.first ?? next
        let openName = open?.dayName ?? ""
        let openDue = open?.scheduled.map(weekday)
        switch (finished != nil, pace) {
        case (true, .complete):
            lead = pick(["That's the whole week, \(done) of \(planned).", "Good work, the week is done.",
                         "All \(planned) in. Enjoy the rest."])
        case (true, .behind):
            if week.daysLeft == 0 {
                lead = "Good work. \(openName) won't make it this week."
            } else if left == 1 {
                lead = week.daysLeft == 1 ? "Good work. Tomorrow is the last chance for \(openName)."
                    : "Good work. Only \(openName) is left, from \(openDue ?? "earlier")."
            } else {
                lead = pick(["Good work, but \(openName) is still open from \(openDue ?? "earlier").",
                             "\(done) of \(planned) done. \(openName) is still waiting."])
            }
        case (true, _) where left == 1:
            lead = pick(["Good work, one more and the week is done.", "Almost there. Only \(openName) is left this week."])
        case (true, .ahead):
            lead = "Ahead of schedule, \(done) of \(planned) done."
        case (true, _):
            lead = pick(["Good work. You're on pace, \(done) of \(planned) done.", "\(done) down, \(left) to go this week."])
        case (false, .complete):
            lead = "All \(planned) done this week. \(firstDay?.name ?? "The plan") starts the next one."
        case (false, .behind) where nextIsToday && open?.dayID != next?.dayID:
            lead = "You're behind. \(openName) is still open from \(openDue ?? "earlier")."
        case (false, .behind) where week.daysLeft == 1 && left > 0:
            lead = "Last day of the week, \(done) of \(planned) done."
        case (false, .behind):
            lead = openDue.map { "You're behind. This was due \($0), and today still works." }
                ?? "You're behind, with \(left) workouts for \(week.daysLeft) days."
        case (false, _) where left == 1:
            lead = "Last one of the week, then you're done."
        case (false, _) where !nextIsToday && next?.scheduled != nil:
            lead = "You're on pace. \(next?.dayName ?? "") is next, on \(next?.scheduled.map(weekday) ?? "")."
        case (false, _) where done == 0:
            lead = "First one of the week."
        case (false, _):
            lead = "You're on pace, \(done) of \(planned) done."
        }

        var extras: [String] = []
        if let record = lifts.records.first {
            extras.append("\(record.name) hit a new best, \(ReviewPrompt.format(record.to)) lb.")
        }
        if let gain = reps.filter({ $0.delta > 1 }).max(by: { $0.delta < $1.delta }) {
            extras.append("\(gain.name) went up \(gain.delta) reps.")
        }
        if let first = ready.first { extras.append("\(first.name) is ready for \(ReviewPrompt.format(first.to)) lb.") }
        if lifts.lowered.count > 1 {
            extras.append("Weights came down on \(lifts.lowered.count) lifts this week.")
        } else if let drop = lifts.lowered.first {
            extras.append("\(drop.name) came down to \(ReviewPrompt.format(drop.to)) lb.")
        }
        if let closest {
            extras.append("\(closest.name) is \(closest.reps) rep\(closest.reps == 1 ? "" : "s") from \(ReviewPrompt.format(closest.weight)) lb.")
        }
        if fullWeeks >= 2 { extras.append("The last \(fullWeeks) weeks were all complete.") }
        if extras.isEmpty, hasPast, let last = past.last, last.doneCount > 0 {
            extras.append("Last week ended at \(last.doneCount) of \(last.entries.count).")
        }
        details = extras
        line = [lead, pick(Array(extras.prefix(3)))].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// "Upper, 14 sets in 30 min"
    private static func describe(_ session: SessionInfo, in snapshot: TrainingSnapshot) -> String {
        let name = snapshot.days.first { $0.id == session.dayID }?.name ?? "Workout"
        let sets = "\(name), \(session.sets.count) set\(session.sets.count == 1 ? "" : "s")"
        guard let end = session.endedAt else { return sets }
        return "\(sets) in \(max(1, Int(end.timeIntervalSince(session.startedAt) / 60))) min"
    }
}

/// How each lift compares with the session before.
struct LiftChanges {
    struct Move: Hashable {
        var name: String
        var from: Double
        var to: Double
    }

    struct Reps: Hashable {
        var slotID: UUID
        var name: String
        var weight: Double
        var total: Int
        var delta: Int
    }

    var raised: [Move] = []
    var lowered: [Move] = []
    /// Raised past everything logged before.
    var records: [Move] = []

    /// Top weights of the sessions since `start`, each against the one before it.
    init(snapshot: TrainingSnapshot, since start: Date) {
        for slot in snapshot.slots.sorted(by: { $0.order < $1.order }) {
            let history = snapshot.history(for: slot.id)
            guard history.count > 1, let latest = history.last, latest.session.startedAt >= start else { continue }
            let tops = history.map { $0.sets.map(\.weight).max() ?? 0 }
            let move = Move(name: slot.exerciseName, from: tops[tops.count - 2], to: tops[tops.count - 1])
            if move.to > move.from {
                raised.append(move)
                // Two sessions in, any increase is a "best".
                if tops.count > 2, move.to > tops.dropLast().max() ?? 0 { records.append(move) }
            } else if move.to < move.from {
                lowered.append(move)
            }
        }
    }

    /// Total reps against the last time, for lifts done with the same top weight and number of sets.
    static func reps(in session: SessionInfo, snapshot: TrainingSnapshot) -> [Reps] {
        snapshot.slots.sorted { $0.order < $1.order }.compactMap { slot in
            let history = snapshot.history(for: slot.id)
            guard let index = history.firstIndex(where: { $0.session.id == session.id }), index > 0 else { return nil }
            let now = history[index].sets, before = history[index - 1].sets
            let weight = now.map(\.weight).max() ?? 0
            guard now.count == before.count, weight == before.map(\.weight).max(),
                  now.allSatisfy({ $0.reps != nil }), before.allSatisfy({ $0.reps != nil }) else { return nil }
            let total = now.compactMap(\.reps).reduce(0, +)
            let delta = total - before.compactMap(\.reps).reduce(0, +)
            return delta == 0 ? nil : Reps(slotID: slot.id, name: slot.exerciseName, weight: weight, total: total, delta: delta)
        }
    }

    /// The lift of a day that needs the fewest reps to earn more weight, when that's within reach.
    static func closest(_ snapshot: TrainingSnapshot, dayID: UUID?) -> (name: String, reps: Int, weight: Double)? {
        snapshot.slots
            .filter { $0.dayID == dayID && !$0.archived && !$0.hasPlannedWeight }
            .sorted { $0.order < $1.order }
            .compactMap { slot -> (name: String, reps: Int, weight: Double)? in
                guard let sets = snapshot.history(for: slot.id).last?.sets, sets.count >= slot.sets,
                      sets.allSatisfy({ $0.reps != nil }), let top = sets.map(\.weight).max(),
                      sets.allSatisfy({ $0.weight == top }) else { return nil }
                let missing = sets.reduce(0) { $0 + max(0, slot.repMax - ($1.reps ?? 0)) }
                return (1...6).contains(missing) ? (slot.exerciseName, missing, top + slot.increment) : nil
            }
            .min { $0.reps < $1.reps }
    }
}

extension SessionInfo {
    /// Logged set by set as it happened. Workouts imported from the note have no rest times, and
    /// their length is made up.
    var isTimed: Bool { endedAt != nil && sets.contains { $0.restSeconds != nil } }
}

extension TrainingSnapshot {
    func setCount(from: Date, to: Date) -> Int {
        sessions.filter { $0.startedAt >= from && $0.startedAt < to }.reduce(0) { $0 + $1.sets.count }
    }
}
