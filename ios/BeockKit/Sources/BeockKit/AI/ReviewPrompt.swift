import Foundation

/// Structured weekly review produced by either AI provider. Kept short on purpose, in the style of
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
        public var id: String { "\(exercise)|\(action)" }

        public init(exercise: String, action: String, reason: String) {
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
    }

    public var headline: String
    public var summary: String
    public var wins: [String]
    public var changes: [Change]

    public init(headline: String, summary: String, wins: [String], changes: [Change]) {
        self.headline = headline
        self.summary = summary
        self.wins = wins
        self.changes = changes
    }

    private enum CodingKeys: String, CodingKey {
        case headline, summary, wins, changes, suggestions
    }

    /// Lenient: every field is optional so an older cached review never fails to decode.
    /// Use `decodeCached(_:)` to tell an old-format review apart.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headline = try c.decodeIfPresent(String.self, forKey: .headline) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        wins = (try? c.decodeIfPresent([String].self, forKey: .wins)) ?? []
        changes = (try? c.decodeIfPresent([Change].self, forKey: .changes)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(headline, forKey: .headline)
        try c.encode(summary, forKey: .summary)
        try c.encode(wins, forKey: .wins)
        try c.encode(changes, forKey: .changes)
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

    /// Enforces the length limits and removes em and en dashes. Apply to every model response.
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
                    reason: ReviewText.clean($0.reason, maxWords: L.reasonWords, sentence: false)
                )
            }
            .filter { !$0.action.isEmpty }
        return WeeklyReviewContent(
            headline: ReviewText.clean(headline, maxWords: L.headlineWords, sentence: false),
            summary: ReviewText.firstSentence(ReviewText.clean(summary, maxWords: L.summaryWords, sentence: true)),
            wins: Array(cleanWins.prefix(L.maxWins)),
            changes: Array(cleanChanges.prefix(L.maxChanges))
        )
    }

    /// JSON schema for Claude structured output. The API rejects `maxItems` and `maxLength`
    /// (only `minItems` 0 or 1 is allowed), so limits live in the descriptions and `sanitized()`.
    public static var jsonSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["headline", "summary", "wins", "changes"],
        "properties": [
            "headline": ["type": "string", "description": "6 words max, Title Case, no period."],
            "summary": ["type": "string", "description": "One sentence, 20 words max, this week vs last."],
            "wins": [
                "type": "array",
                "description": "0 to 3 items.",
                "items": ["type": "string", "description": "10 words max, with a number."],
            ],
            "changes": [
                "type": "array",
                "description": "0 to 3 concrete actions for next week.",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["exercise", "action", "reason"],
                    "properties": [
                        "exercise": ["type": "string", "description": "Exercise or day name, or empty."],
                        "action": ["type": "string", "description": "The change, e.g. \"205 → 210 lb\" or \"Add 1 set\"."],
                        "reason": ["type": "string", "description": "12 words max, with a number."],
                    ],
                ],
            ],
        ],
    ] }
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
    You write the training review in Beock, a strength-training log. Progression rule: when every set \
    hits the top of the rep range, add one increment and drop to the bottom. Weights are lb; "/side" \
    means per arm or leg.

    Style:
    - Plain words. Numbers over adjectives.
    - Never use em dashes or en dashes. Use commas or periods.
    - No greetings, sign-offs, hedging, generic fitness tips or medical claims.
    - Use only the data given. If it is thin, say so in the summary.
    - Only weeks listed under Adherence count. Never call weeks before them missed or skipped: \
    the account didn't exist yet.

    Fields:
    - headline: 6 words max, like "Four Sessions, Push Up 5%".
    - summary: one sentence, 20 words max, on how training is going lately (this week vs last when it helps).
    - wins: always [].
    - changes: exactly 1, the single most useful change for next week. exercise: exercise or day name, or "". \
    action: the change, like "205 → 210 lb" or "Add 1 set". reason: 12 words max, like \
    "Hit all reps 2 weeks running". Use the weights under "Ready to increase weight".
    """

    /// - Parameter compact: shorter context for the on-device model (smaller context window).
    public static func userMessage(
        snapshot: TrainingSnapshot, health: HealthSeries, now: Date = .now, calendar: Calendar = .beock,
        compact: Bool = false
    ) -> String {
        var out: [String] = []
        let fmt = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        let thisWeek = calendar.weekStart(for: now)
        out.append("Today: \(now.formatted(fmt)). Weeks start Monday.")

        if !compact {
            out.append("\n# Plan (sets×reps)")
            for day in snapshot.days {
                let slots = snapshot.slots
                    .filter { $0.dayID == day.id && !$0.archived }
                    .sorted { $0.order < $1.order }
                    .map { "\($0.exerciseName) \($0.sets)×\($0.repMin)-\($0.repMax)" }
                out.append("\(day.name): \(slots.joined(separator: "; "))")
            }
        }

        if let since = snapshot.countingSince {
            let start = calendar.weekStart(for: since).formatted(.dateTime.month(.abbreviated).day())
            out.append("\n# Adherence, oldest week first. Counted from \(start), the week the account was created; earlier weeks are not scored.")
        } else {
            out.append("\n# Adherence, oldest week first")
        }
        for week in Analytics.adherence(snapshot, weeks: adherenceWeeks(compact: compact), now: now, calendar: calendar) {
            let marks = week.entries.map { "\($0.dayName)=\($0.status.rawValue)" }.joined(separator: ", ")
            out.append("\(week.weekStart.formatted(.dateTime.month(.abbreviated).day())): \(marks)")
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

        let days = compact ? 7 : 14
        out.append("\n# Sessions, last \(days) days (weight×reps)")
        let cutoff = calendar.date(byAdding: .day, value: -days, to: now) ?? now
        for session in snapshot.sessions where session.startedAt >= cutoff {
            let dayName = snapshot.days.first { $0.id == session.dayID }?.name ?? "Unplanned"
            out.append("\(session.startedAt.formatted(fmt)), \(dayName)")
            let bySlot = Dictionary(grouping: session.sets, by: \.slotID)
            let ordered = bySlot.sorted { (snapshot.slot($0.key)?.order ?? 0) < (snapshot.slot($1.key)?.order ?? 0) }
            for (slotID, sets) in ordered {
                let name = snapshot.slot(slotID)?.exerciseName ?? "Unknown"
                let detail = sets.sorted { $0.setNumber < $1.setNumber }
                    .map { "\(format($0.weight))×\($0.reps.map(String.init) ?? "?")" }
                    .joined(separator: " ")
                out.append("  \(name): \(detail)")
            }
        }

        let trend = Analytics.categoryTrend(snapshot, weeks: compact ? 4 : 8, now: now, calendar: calendar)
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

        let nudges = Analytics.nudges(snapshot, now: now, calendar: calendar)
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

    static func adherenceWeeks(compact: Bool) -> Int { compact ? 3 : 6 }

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
    static func readyToIncrease(_ snapshot: TrainingSnapshot) -> [(name: String, day: String, from: Double, to: Double)] {
        Analytics.progressionReady(snapshot).compactMap { slot in
            guard let last = snapshot.history(for: slot.id).last else { return nil }
            let sets = last.sets.map { LoggedSet(weight: $0.weight, reps: $0.reps) }
            guard case let .increase(from, to) = Progression.advise(slot.target, lastSession: sets, currentWeight: nil).kind
            else { return nil }
            return (slot.exerciseName, slot.dayName, from, to)
        }
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
