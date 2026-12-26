import Foundation
import SwiftData

/// What the model returns. Its suggestion names an exercise or day; `resolved(in:)` checks it
/// against the plan and turns it into a change the app can make.
public struct ReviewDraft: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// `keep`: change nothing.
        case keep, weight, sets, reps, schedule, start
    }

    public struct Suggestion: Codable, Sendable, Hashable {
        public var kind: Kind
        public var exercise: String
        public var day: String
        /// New weight in lb, set count, or bottom of the rep range.
        public var value: Double
        /// Top of the rep range.
        public var valueMax: Double
        /// English weekday name for `schedule`.
        public var weekday: String
        public var reason: String

        public init(kind: Kind, exercise: String = "", day: String = "", value: Double = 0, valueMax: Double = 0,
                    weekday: String = "", reason: String) {
            self.kind = kind
            self.exercise = exercise
            self.day = day
            self.value = value
            self.valueMax = valueMax
            self.weekday = weekday
            self.reason = reason
        }
    }

    public var headline: String
    public var summary: String
    public var suggestion: Suggestion

    public init(headline: String, summary: String, suggestion: Suggestion) {
        self.headline = headline
        self.summary = summary
        self.suggestion = suggestion
    }

    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// JSON schema for Claude structured output. Limits live in the descriptions, `resolved(in:)`
    /// and `sanitized()`, since the API rejects most length and range constraints.
    public static var jsonSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["headline", "summary", "suggestion"],
        "properties": [
            "headline": ["type": "string", "description": "6 words max, Title Case, no period."],
            "summary": ["type": "string", "description": "One sentence, 20 words max, this week vs last."],
            "suggestion": [
                "type": "object",
                "additionalProperties": false,
                "required": ["kind", "exercise", "day", "value", "valueMax", "weekday", "reason"],
                "properties": [
                    "kind": ["type": "string", "enum": Kind.allCases.map(\.rawValue),
                             "description": "keep when nothing should change."],
                    "exercise": ["type": "string", "description": "Exact exercise name for weight, sets and reps, else empty."],
                    "day": ["type": "string", "description": "Exact plan day name. Empty for keep."],
                    "value": ["type": "number", "description": "weight: new lb. sets: new set count. reps: new bottom of the range. Else 0."],
                    "valueMax": ["type": "number", "description": "reps: new top of the range. Else 0."],
                    "weekday": ["type": "string", "enum": [""] + weekdays, "description": "schedule: the new weekday. Else empty."],
                    "reason": ["type": "string", "description": "12 words max, the evidence."],
                ],
            ],
        ],
    ] }

    /// The review to show. When the model's suggestion can't be carried out (unknown exercise,
    /// impossible weight, nothing to change), a lift that earned more weight takes its place, or else
    /// the plan stays as it is.
    public func resolved(in context: ModelContext) throws -> WeeklyReviewContent {
        if suggestion.kind == .keep {
            let reason = suggestion.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return WeeklyReviewContent(headline: headline, summary: summary, wins: [], changes: [],
                                       keep: reason.isEmpty ? try Self.keepReason(in: context) : reason).sanitized()
        }
        let days = try context.fetch(FetchDescriptor<PlanDay>(sortBy: [SortDescriptor(\.order)]))
        let change = Self.change(for: suggestion, days: days) ?? Self.fallback(days: days)
        return WeeklyReviewContent(headline: headline, summary: summary, wins: [], changes: change.map { [$0] } ?? [],
                                   keep: change == nil ? try Self.keepReason(in: context) : nil)
            .sanitized()
    }

    private static func keepReason(in context: ModelContext) throws -> String {
        ReviewPrompt.keepReason(try TrainingSnapshot(context: context))
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(b.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    private static func change(for s: Suggestion, days: [PlanDay]) -> WeeklyReviewContent.Change? {
        guard s.value.isFinite, s.valueMax.isFinite, abs(s.value) < 5000, abs(s.valueMax) < 5000 else { return nil }
        let day = days.first { same($0.name, s.day) }

        switch s.kind {
        case .schedule:
            guard let day, let index = weekdays.firstIndex(where: { same($0, s.weekday) }),
                  // One workout a day: a taken weekday would hide one of the two.
                  !days.contains(where: { $0.weekday == index + 1 }) else { return nil }
            return .init(exercise: day.name, action: "Move to \(weekdays[index])", reason: s.reason,
                         planChange: .schedule(dayID: day.id, weekday: index + 1))
        case .start:
            guard let day, !day.activeSlots.isEmpty else { return nil }
            return .init(exercise: day.name, action: "Train it next", reason: s.reason, planChange: .start(dayID: day.id))
        case .keep:
            return nil
        case .weight, .sets, .reps:
            break
        }

        // The same exercise can be on two days: without the right day, only an unambiguous one counts.
        let matches = days.flatMap(\.activeSlots).filter { same($0.displayName, s.exercise) }
        guard let slot = matches.first(where: { $0.day?.id == day?.id }) ?? (matches.count == 1 ? matches[0] : nil)
        else { return nil }

        switch s.kind {
        case .weight:
            return weightChange(slot, to: s.value, reason: s.reason)
        case .sets:
            let sets = Int(s.value.rounded())
            guard (1...10).contains(sets), sets != slot.sets, abs(sets - slot.sets) <= 2 else { return nil }
            return .init(exercise: slot.displayName, action: "\(slot.sets) → \(sets) sets", reason: s.reason,
                         planChange: .sets(slotID: slot.id, to: sets))
        case .reps:
            let low = Int(s.value.rounded()), high = Int(s.valueMax.rounded())
            guard low >= 1, high >= low, high <= 50, low != slot.repMin || high != slot.repMax else { return nil }
            return .init(exercise: slot.displayName, action: "\(range(slot.repMin, slot.repMax)) → \(range(low, high)) reps",
                         reason: s.reason, planChange: .reps(slotID: slot.id, min: low, max: high))
        case .keep, .schedule, .start:
            return nil
        }
    }

    private static func range(_ low: Int, _ high: Int) -> String { low == high ? "\(low)" : "\(low)-\(high)" }

    private static func weightChange(_ slot: PlanSlot, to value: Double, reason: String) -> WeeklyReviewContent.Change? {
        guard value > 0, let current = slot.currentWeight else { return nil }
        // The log has to back it: up only once every set hit the top of the range, down only when a set
        // fell short of it. A weight just changed in the plan gets trained first.
        if value > current {
            guard slot.advice().isIncrease else { return nil }
        } else {
            guard !slot.hasPlannedWeight, slot.lastSessionSets.contains(where: { ($0.reps ?? .max) < slot.repMin }) else { return nil }
        }
        // The last set may have been a lighter one: an increase counts from the top weight.
        let from = if case let .increase(top, _) = slot.advice().kind { top } else { current }
        let steps = slot.exercise?.weightSteps ?? WeightSteps(start: 0, step: 5)
        // Weights already off the steps (12.5 on a 5 lb step) move by whole steps, as advice does.
        let to = max(steps.start, from + ((value - from) / steps.step).rounded() * steps.step)
        // Two steps up at most, and no more than a third down.
        guard to != from, to <= from + 2 * steps.step, to >= from * 2 / 3 || to == from - steps.step, to > 0
        else { return nil }
        return .init(exercise: slot.displayName,
                     action: "\(ReviewPrompt.format(from)) → \(ReviewPrompt.format(to)) lb", reason: reason,
                     planChange: .weight(slotID: slot.id, from: from, to: to))
    }

    /// The first exercise ready for more weight.
    private static func fallback(days: [PlanDay]) -> WeeklyReviewContent.Change? {
        for slot in days.flatMap(\.activeSlots) {
            guard case let .increase(_, to) = slot.advice().kind,
                  let change = weightChange(slot, to: to, reason: "Every set hit \(slot.repMax) reps last time")
            else { continue }
            return change
        }
        return nil
    }
}
