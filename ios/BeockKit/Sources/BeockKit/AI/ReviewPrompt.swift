import Foundation

/// Structured weekly review, made from either AI provider's `ReviewDraft`. Kept short on purpose, in the style of
/// Apple Health highlights: a few-word headline, one sentence, then compact rows.
public struct WeeklyReviewContent: Codable, Sendable, Hashable {
    /// One concrete change for next week, e.g. exercise "Chest press", action "205 → 210 lb",
    /// reason "Hit all reps 2 weeks running".
    public struct Change: Codable, Sendable, Hashable, Identifiable {
        /// Exercise, slot or day the change applies to. Empty when it applies to the whole week.
        public var exercise: String
        /// The change itself: "205 → 210 lb", "Add 1 set", "Train Thursday".
        public var action: String
        public var reason: String
        /// What the button under the suggestion does.
        public var planChange: PlanChange?
        public var id: String { "\(exercise)|\(action)" }

        public init(exercise: String, action: String, reason: String, planChange: PlanChange? = nil) {
            self.planChange = planChange
            self.exercise = exercise
            self.action = action
            self.reason = reason
        }
    }

    public enum Limits {
        public static let headlineWords = 6
        public static let summaryWords = 20
        public static let maxWins = 0
        public static let winWords = 10
        public static let maxChanges = 1
        public static let exerciseWords = 6
        public static let actionWords = 6
        public static let reasonWords = 12
        public static let keepWords = 18
    }

    public var headline: String
    public var summary: String
    public var wins: [String]
    public var changes: [Change]
    /// Why the plan should stay as it is. Set instead of a change when nothing needs one.
    public var keep: String?

    public init(headline: String, summary: String, wins: [String], changes: [Change], keep: String? = nil) {
        self.keep = keep
        self.headline = headline
        self.summary = summary
        self.wins = wins
        self.changes = changes
    }

    private enum CodingKeys: String, CodingKey {
        case headline, summary, wins, changes, keep, suggestions
    }

    /// Lenient: every field is optional so an older cached review never fails to decode.
    /// Use `decodeCached(_:)` to tell an old-format review apart.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headline = try c.decodeIfPresent(String.self, forKey: .headline) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        wins = (try? c.decodeIfPresent([String].self, forKey: .wins)) ?? []
        changes = (try? c.decodeIfPresent([Change].self, forKey: .changes)) ?? []
        keep = try? c.decodeIfPresent(String.self, forKey: .keep)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(headline, forKey: .headline)
        try c.encode(summary, forKey: .summary)
        try c.encode(wins, forKey: .wins)
        try c.encode(changes, forKey: .changes)
        try c.encodeIfPresent(keep, forKey: .keep)
    }

    /// Decodes a stored review. Returns nil for the old long-form format (it had `suggestions` and
    /// no `changes`) or anything unreadable, so the caller shows "Generate" instead.
    public static func decodeCached(_ data: Data) -> WeeklyReviewContent? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["changes"] != nil,
              let content = try? JSONDecoder().decode(WeeklyReviewContent.self, from: data)
        else { return nil }
        let clean = content.sanitized()
        return clean.headline.isEmpty && clean.summary.isEmpty ? nil : clean
    }

    /// Enforces the length limits and removes em and en dashes. `ReviewDraft.resolved(in:)` applies it.
    public func sanitized() -> WeeklyReviewContent {
        typealias L = Limits
        let cleanWins = wins
            .map { ReviewText.clean($0, maxWords: L.winWords, sentence: false) }
            .filter { !$0.isEmpty }
        let cleanChanges = changes
            .map {
                Change(
                    exercise: ReviewText.clean($0.exercise, maxWords: L.exerciseWords, sentence: false),
                    action: ReviewText.clean($0.action, maxWords: L.actionWords, sentence: false),
                    reason: ReviewText.clean($0.reason, maxWords: L.reasonWords, sentence: false),
                    planChange: $0.planChange
                )
            }
            .filter { !$0.action.isEmpty }
        return WeeklyReviewContent(
            headline: ReviewText.clean(headline, maxWords: L.headlineWords, sentence: false),
            summary: ReviewText.firstSentence(ReviewText.clean(summary, maxWords: L.summaryWords, sentence: true)),
            wins: Array(cleanWins.prefix(L.maxWins)),
            changes: Array(cleanChanges.prefix(L.maxChanges)),
            keep: keep.map { ReviewText.clean($0, maxWords: L.keepWords, sentence: true) }
        )
    }
}

/// Text cleanup for model output: no em or en dashes, word limits, tidy punctuation.
public enum ReviewText {
    /// Replaces dashes (8–12 becomes 8-12; any other em or en dash becomes a comma), collapses
    /// whitespace and cuts to `maxWords`. `sentence` ends the text with a period; otherwise a
    /// trailing period is dropped.
    public static func clean(_ text: String, maxWords: Int, sentence: Bool) -> String {
        var s = text
        s = s.replacingOccurrences(of: #"(\d)\s*[–—]\s*(\d)"#, with: "$1-$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s*(?:[–—―]|--)\s*"#, with: ", ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s*,\s*([,.;:!?])"#, with: "$1", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:")))

        var words = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let truncated = words.count > maxWords
        if truncated { words = Array(words.prefix(maxWords)) }
        s = words.joined(separator: " ")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: ",;: "))
        if s.isEmpty { return s }

        if sentence {
            if truncated { s = s.trimmingCharacters(in: CharacterSet(charactersIn: ".!?")) }
            if let last = s.last, !".!?".contains(last) { s += "." }
        } else {
            while s.hasSuffix(".") && !s.hasSuffix("..") { s.removeLast() }
        }
        return s
    }

    /// Keeps only the first sentence of a short paragraph.
    public static func firstSentence(_ text: String) -> String {
        guard let range = text.range(of: #"[.!?](\s+)(?=[A-Z])"#, options: .regularExpression) else { return text }
        return String(text[..<text.index(after: range.lowerBound)])
    }
}

/// Health summaries per metric: day ("yyyy-MM-dd") -> value.
public typealias HealthSeries = [HealthMetric: [String: Double]]

public enum ReviewPrompt {
    public static let system = """
    You are the strength coach writing the training review in Beock, a strength-training log. The \
    person follows a fixed plan with double progression: stay at a weight until every set hits the top \
    of the rep range, then add one increment and drop to the bottom. Weights are lb, per side where marked.

    First decide whether anything should change. Most weeks the plan is working and the right call is \
    keep: progress comes from repeating it. Change something only when the log makes the case by itself.

    Pick one kind:
    - keep: change nothing. Right when lifts are gaining reps inside their range, when a weight was just \
    changed in the plan and hasn't been trained yet, when there are only a session or two to judge by, or \
    when the case for a change is thin. Never invent a change to have something to say.
    - weight: a lift under "Ready to increase weight", or one under "Too heavy" for 2 sessions running. \
    value is the new lb from that list.
    - reps: a lift under "Stuck", or one whose increment is too big a jump for its range. value and \
    valueMax are the new range.
    - sets: a muscle clearly short of work next to the others over full weeks, or a lift whose last sets \
    are never finished. value is the new count.
    - schedule: a day skipped in 2 or more finished weeks, moved to a free weekday.
    - start: a day that is behind and still fits this week, when that matters more than any lift.

    Weigh the evidence: 2 sessions beat 1, a main lift beats an accessory, and one bad set is noise. \
    Don't repeat the last review's suggestion if it was done; judge how it went.

    Facts:
    - Use only the data given, and copy exercise and day names exactly.
    - Only weeks under Adherence count. The account didn't exist before them, so never call earlier weeks missed.
    - This week isn't over. A day marked behind can still be done, so never call it missed, and don't \
    compare this week's totals with a whole week.

    Fields, in plain words, with numbers over adjectives:
    - headline: 6 words max, like "Four Sessions, Push Up 5%".
    - summary: one sentence, 20 words max, the most telling thing in the log lately. Not a list of counts.
    - reason: 12 words max, the evidence, like "Hit all reps 2 weeks running". For keep, why the plan \
    should stay, like "Rows and presses both gained reps at the same weight".
    No em or en dashes, greetings, hedging, generic fitness tips or medical claims.
    """

    /// For the on-device model. It can't weigh a training log, so `suggestion` decides what to change
    /// and the model only words the headline and summary.
    public static let compactSystem = """
    You word the short review in a strength-training log. You get what the log shows and what to do next.

    - headline: 6 words max, on how the week is going.
    - summary: one sentence, 20 words max, saying the most telling thing about the week in your own words.

    Use only the names, days and numbers you are given, unchanged, and add nothing else. Speak to the \
    person as "you". Plain words, no dashes, greetings, advice or medical claims.
    """

    /// The change the log backs most clearly: a lift that earned more weight, then one too heavy for
    /// its range 2 sessions running. Otherwise keep the plan.
    public static func suggestion(_ snapshot: TrainingSnapshot) -> ReviewDraft.Suggestion {
        if let lift = readyToIncrease(snapshot).first {
            return .init(kind: .weight, exercise: lift.name, day: lift.day, value: lift.to,
                         reason: "Every set hit the top of the range last time")
        }
        if let lift = tooHeavy(snapshot).first(where: { $0.sessions > 1 }) {
            return .init(kind: .weight, exercise: lift.name, day: lift.day, value: lift.to,
                         reason: "Most sets under the rep range \(lift.sessions) sessions running")
        }
        return .init(kind: .keep, reason: keepReason(snapshot))
    }

    /// What the on-device model gets, with `compactSystem`.
    public static func compactMessage(snapshot: TrainingSnapshot, now: Date = .now, calendar: Calendar = .beock) -> String {
        let pulse = TrainingPulse(snapshot: snapshot, now: now, calendar: calendar)
        let next = suggestion(snapshot)
        let decision = next.kind == .keep ? "Keep the plan as it is. \(next.reason)"
            : "\(next.exercise) to \(format(next.value)) lb. \(next.reason)."
        return (["What the log shows:", "- \(pulse.lead)"] + pulse.details.map { "- \($0)" }
            + ["What to do next: \(decision)"]).joined(separator: "\n")
    }

    /// The on-device model's review, with our own words for any it made up a number in.
    public static func checked(
        _ draft: ReviewDraft, against message: String, snapshot: TrainingSnapshot, now: Date = .now,
        calendar: Calendar = .beock
    ) -> ReviewDraft {
        let known = PulsePrompt.numbers(in: message)
        func isTrue(_ text: String) -> Bool { PulsePrompt.numbers(in: text).isSubset(of: known) }
        var draft = draft
        if !isTrue(draft.headline) { draft.headline = "This Week" }
        if !isTrue(draft.summary) { draft.summary = TrainingPulse(snapshot: snapshot, now: now, calendar: calendar).lead }
        return draft
    }

    /// Why nothing should change, from the log.
    static func keepReason(_ snapshot: TrainingSnapshot) -> String {
        let active = snapshot.slots.filter { !$0.archived && $0.dayID != nil }
        let changed = active.filter(\.hasPlannedWeight).count
        if changed > 1 { return "\(changed) weights were just changed. Train them before changing more." }
        let gained = active.filter { slot in
            guard let last = snapshot.history(for: slot.id).last?.session else { return false }
            return LiftChanges.reps(in: last, snapshot: snapshot).contains { $0.slotID == slot.id && $0.delta > 0 }
        }.count
        if gained > 1 { return "\(gained) lifts gained reps at the same weight last time. Keep going." }
        return "No lift has earned more weight yet. Keep adding reps."
    }

    /// Everything Claude gets.
    /// - Parameter previous: what the last review suggested and whether it was done, from `describe`.
    public static func userMessage(
        snapshot: TrainingSnapshot, health: HealthSeries, now: Date = .now, calendar: Calendar = .beock,
        previous: String? = nil
    ) -> String {
        var out: [String] = []
        let fmt = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        let thisWeek = calendar.weekStart(for: now)
        out.append("Today: \(now.formatted(fmt)). Weeks start Monday.")

        out.append("\n# Where things stand")
        out.append(contentsOf: TrainingPulse(snapshot: snapshot, now: now, calendar: calendar).facts.dropFirst())
        if let previous { out.append("Last review: \(previous)") }

        out.append("\n# Plan (sets×reps), with each lift's last sessions, newest first (weight×reps of each set)")
        let shortDate = Date.FormatStyle.dateTime.month(.abbreviated).day()
        for day in snapshot.days {
            let weekday = day.weekday.flatMap { (1...7).contains($0) ? ReviewDraft.weekdays[$0 - 1] : nil }
            out.append("\(day.name)\(weekday.map { " (on \($0))" } ?? "")")
            let slots = snapshot.slots.filter { $0.dayID == day.id && !$0.archived }.sorted { $0.order < $1.order }
            for slot in slots {
                var line = "  \(slot.exerciseName) \(slot.sets)×\(slot.repMin)-\(slot.repMax), +\(format(slot.increment)) lb steps"
                if slot.hasPlannedWeight, let weight = slot.currentWeight {
                    line += ", plan just changed to \(format(weight)) lb, not trained yet"
                }
                let sessions = snapshot.history(for: slot.id).suffix(5).reversed().map {
                    "\($0.session.startedAt.formatted(shortDate)) \(describe($0.sets))"
                }
                out.append("\(line): \(sessions.isEmpty ? "never logged" : sessions.joined(separator: "; "))")
            }
        }

        if let since = snapshot.countingSince {
            let start = calendar.weekStart(for: since).formatted(.dateTime.month(.abbreviated).day())
            out.append("\n# Adherence, oldest week first. Counted from \(start), the week the account was created; earlier weeks are not scored.")
        } else {
            out.append("\n# Adherence, oldest week first")
        }
        for week in Analytics.adherence(snapshot, weeks: adherenceWeeks(compact: false), now: now, calendar: calendar) {
            let marks = week.entries.map { "\($0.dayName)=\($0.status.rawValue)" }.joined(separator: ", ")
            let left = week.weekStart == thisWeek
                ? " (this week, \(week.daysLeft) day\(week.daysLeft == 1 ? "" : "s") left)" : ""
            out.append("\(week.weekStart.formatted(.dateTime.month(.abbreviated).day()))\(left): \(marks)")
        }

        out.append("\n# Sets per muscle")
        let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek) ?? thisWeek
        for (label, start) in [("This week", thisWeek), ("Last week", lastWeek)] {
            let counts = Analytics.setsPerMuscle(snapshot, weekStart: start, calendar: calendar)
            let text = Muscle.allCases.compactMap { muscle in
                (counts[muscle] ?? 0) > 0 ? "\(muscle.label) \(counts[muscle] ?? 0)" : nil
            }.joined(separator: ", ")
            out.append("\(label): \(text.isEmpty ? "none" : text)")
        }

        let trend = Analytics.categoryTrend(snapshot, weeks: 8, now: now, calendar: calendar)
        if !trend.isEmpty {
            out.append("\n# Strength trend (avg % change in est. 1RM, weekly)")
            for category in MovementCategory.allCases {
                let values = trend.filter { $0.category == category }.map { String(format: "%+.0f%%", $0.percentChange) }
                if !values.isEmpty { out.append("\(category.label): \(values.joined(separator: " "))") }
            }
        }

        let ready = readyToIncrease(snapshot)
        if !ready.isEmpty {
            out.append("\n# Ready to increase weight")
            ready.forEach { out.append("\($0.name) (\($0.day)): \(format($0.from)) → \(format($0.to)) lb") }
        }

        let heavy = tooHeavy(snapshot)
        if !heavy.isEmpty {
            out.append("\n# Too heavy (most sets under the rep range)")
            heavy.forEach {
                out.append("\($0.name) (\($0.day)): \(format($0.from)) → \(format($0.to)) lb, "
                    + "\($0.sessions) session\($0.sessions == 1 ? "" : "s") running")
            }
        }

        let stuck = stuck(snapshot)
        if !stuck.isEmpty {
            out.append("\n# Stuck (no more reps over 3 sessions at one weight)")
            stuck.forEach { out.append("\($0.exerciseName) (\($0.dayName))") }
        }

        // Listed by name above.
        let nudges = Analytics.nudges(snapshot, now: now, calendar: calendar).filter { $0.kind != .progressionReady }
        if !nudges.isEmpty {
            out.append("\n# Flags")
            nudges.forEach { out.append("\($0.title)") }
        }

        let lines = healthAverages(health, now: now, calendar: calendar).map { item in
            "\(item.metric.label): \(item.thisWeek.map(format) ?? "n/a") vs \(item.lastWeek.map(format) ?? "n/a") \(item.metric.unit)"
        }
        if !lines.isEmpty {
            out.append("\n# Health, daily avg this week vs last")
            out.append(contentsOf: lines)
        }
        return out.joined(separator: "\n")
    }

    static func adherenceWeeks(compact: Bool) -> Int { compact ? 2 : 6 }

    /// Daily averages this week and last, for each metric with data in either.
    static func healthAverages(
        _ health: HealthSeries, now: Date, calendar: Calendar
    ) -> [(metric: HealthMetric, thisWeek: Double?, lastWeek: Double?)] {
        let thisWeek = calendar.weekStart(for: now)
        let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek) ?? thisWeek
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.dateFormat = "yyyy-MM-dd"
        func average(_ series: [String: Double], from: Date) -> Double? {
            let values = (0..<7).compactMap { offset -> Double? in
                guard let date = calendar.date(byAdding: .day, value: offset, to: from) else { return nil }
                return series[dayFormatter.string(from: date)]
            }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        return HealthMetric.allCases.compactMap { metric in
            guard let series = health[metric] else { return nil }
            let current = average(series, from: thisWeek)
            let previous = average(series, from: lastWeek)
            guard current != nil || previous != nil else { return nil }
            return (metric, current, previous)
        }
    }

    /// Slots whose last session hit the top of the range, with the weights double progression gives.
    static func readyToIncrease(
        _ snapshot: TrainingSnapshot, dayID: UUID? = nil
    ) -> [(name: String, day: String, from: Double, to: Double)] {
        Analytics.progressionReady(snapshot).filter { dayID == nil || $0.dayID == dayID }.compactMap { slot in
            guard let last = snapshot.history(for: slot.id).last else { return nil }
            let sets = last.sets.map { LoggedSet(weight: $0.weight, reps: $0.reps) }
            guard case let .increase(from, to) = Progression.advise(slot.target, lastSession: sets, currentWeight: nil).kind
            else { return nil }
            return (slot.exerciseName, slot.dayName, from, to)
        }
    }

    /// Lifts with most sets under the rep range at the plan's weight, one step down, and for how many
    /// sessions in a row. Not ones whose weight was changed since.
    static func tooHeavy(
        _ snapshot: TrainingSnapshot
    ) -> [(name: String, day: String, from: Double, to: Double, sessions: Int)] {
        snapshot.slots.filter { !$0.archived && !$0.hasPlannedWeight }.compactMap { slot in
            let short = snapshot.history(for: slot.id).reversed().prefix { entry in
                let reps = entry.sets.compactMap(\.reps)
                return !reps.isEmpty && reps.filter { $0 < slot.repMin }.count * 2 > reps.count
            }
            guard let from = short.first?.sets.map(\.weight).max(), from - slot.increment > 0 else { return nil }
            return (slot.exerciseName, slot.dayName, from, from - slot.increment, short.count)
        }
    }

    /// Lifts done 3 times at one weight without a rep gained.
    static func stuck(_ snapshot: TrainingSnapshot) -> [SlotInfo] {
        snapshot.slots.filter { slot in
            let last = snapshot.history(for: slot.id).suffix(3).map(\.sets)
            guard !slot.archived, !slot.hasPlannedWeight, last.count == 3,
                  last.allSatisfy({ $0.allSatisfy { $0.reps != nil } }),
                  Set(last.map { $0.map(\.weight).max() }).count == 1,
                  !Progression.allSetsHitTop(slot.target, lastSession: last[2].map { LoggedSet(weight: $0.weight, reps: $0.reps) })
            else { return false }
            let totals = last.map { $0.compactMap(\.reps).reduce(0, +) }
            return totals[2] <= totals[0] && totals[1] <= totals[0]
        }
    }

    /// "205×7,6,8,6", or "145×8 130×8,8" when the weight changed between sets.
    private static func describe(_ sets: [SetInfo]) -> String {
        var groups: [(weight: Double, reps: [String])] = []
        for set in sets {
            let reps = set.reps.map(String.init) ?? "?"
            if groups.last?.weight == set.weight {
                groups[groups.count - 1].reps.append(reps)
            } else {
                groups.append((set.weight, [reps]))
            }
        }
        return groups.map { "\(format($0.weight))×\($0.reps.joined(separator: ","))" }.joined(separator: " ")
    }

    /// What a review suggested, for the next one to build on: "Dec 20, Chest press 205 → 210 lb, done".
    public static func describe(_ review: WeeklyReviewContent, from date: Date, isApplied: Bool) -> String {
        let when = date.formatted(.dateTime.month(.abbreviated).day())
        guard let change = review.changes.first else { return "\(when), keep the plan as is" }
        return "\(when), \(change.exercise) \(change.action), \(isApplied ? "done" : "not done")"
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
