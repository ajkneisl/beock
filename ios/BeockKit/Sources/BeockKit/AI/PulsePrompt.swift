import Foundation

/// Claude's version of the line under the Summary title, written from `TrainingPulse.facts`. Apple's
/// on-device model isn't asked: given the same facts it praised workouts that hadn't been done.
public enum PulsePrompt {
    public static let system = """
    You write the one line under the title on the home screen of Beock, a strength-training log. It \
    tells the person where they stand, from their own data.

    Sound like a training partner who has read the log: direct, warm, a little dry. Speak to them as "you".

    Pick what matters most right now, then add one detail from the facts they'd find interesting: a lift \
    that moved, weights that came down, a workout still open, being close to more weight, this week \
    against last. Say what it means for them. Don't list facts.

    Rules:
    - One or two short sentences, 18 words at most in total.
    - Every number must come from the facts, unchanged. Don't work out new ones.
    - Be honest. If they're behind, say so and name the workout. Lighter weights are a fact, not a failure.
    - The title is already on screen, so don't repeat it, and never answer with just sets and minutes.
    - Different angle and wording from the recent lines.
    - No greetings, questions, emoji, exclamation marks, dashes or medical claims.

    Lines in the right voice, about other people:
    Good work, one more and the week is done. Rows went up to 140 lb.
    You're behind. Legs is still open from Wednesday, and today is free.
    Weights came down on 3 lifts this week, but the reps are back.
    On pace. Bench needs 2 more reps for 190 lb.
    """

    /// - Parameter title: what's shown above the line.
    /// - Parameter recent: the last few lines, so this one is different.
    public static func userMessage(pulse: TrainingPulse, title: String, recent: [String]) -> String {
        var out = ["Title on screen: \(title)", "", "Facts:"]
        out += pulse.facts.map { "- \($0)" }
        if !recent.isEmpty {
            out += ["", "Recent lines, don't reuse:"] + recent.map { "- \($0)" }
        }
        return out.joined(separator: "\n")
    }

    /// JSON schema for Claude structured output.
    public static var jsonSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["line"],
        "properties": ["line": ["type": "string", "description": "One or two short sentences, 18 words at most."]],
    ] }

    static let maxWords = 26

    /// The model's line, tidied. Nil when it's too long, uses a number or weekday it wasn't given, or
    /// gets the pace wrong; `TrainingPulse.line` is shown instead.
    public static func accept(_ text: String, pulse: TrainingPulse) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
        guard trimmed.split(whereSeparator: \.isWhitespace).count <= maxWords else { return nil }
        let line = ReviewText.clean(trimmed, maxWords: maxWords, sentence: true)
        guard !line.isEmpty else { return nil }

        let source = pulse.facts.joined(separator: " ")
        guard numbers(in: line).isSubset(of: numbers(in: source)) else { return nil }
        guard !ReviewDraft.weekdays.contains(where: { line.contains($0) && !source.contains($0) }) else { return nil }

        let lower = line.lowercased()
        func says(_ phrases: String...) -> Bool { phrases.contains { lower.contains($0) } }
        if says("on pace", "on track", "on schedule"), pace(pulse, isOneOf: .behind) { return nil }
        if says("behind"), !pace(pulse, isOneOf: .behind) { return nil }
        if says("ahead of"), !pace(pulse, isOneOf: .ahead, .complete) { return nil }
        return line
    }

    private static func pace(_ pulse: TrainingPulse, isOneOf options: TrainingPulse.Pace...) -> Bool {
        options.contains(pulse.pace)
    }

    private static let numberWords = ["two": 2.0, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                                      "eight": 8, "nine": 9, "ten": 10]

    /// Numbers written as digits or as words. "One" is left out: "one more" isn't a claim.
    static func numbers(in text: String) -> Set<Double> {
        let plain = text.replacingOccurrences(of: #"(\d),(\d{3})"#, with: "$1$2", options: .regularExpression)
        let digits = plain.matches(of: /\d+(?:\.\d+)?/).compactMap { Double($0.output) }
        let words = plain.lowercased().split { !$0.isLetter }.compactMap { numberWords[String($0)] }
        return Set(digits + words)
    }
}
