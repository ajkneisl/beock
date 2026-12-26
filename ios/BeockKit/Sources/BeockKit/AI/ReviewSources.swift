import Foundation

/// What a weekly review was built from, in a line or two.
public struct ReviewSources: Sendable, Hashable {
    /// Weeks scored for attendance, and the workouts logged in them.
    public var weeks: Int
    public var workouts: Int
    public var usesHealth: Bool

    public init(snapshot: TrainingSnapshot, health: HealthSeries, compact: Bool, now: Date = .now,
                calendar: Calendar = .beock) {
        let scored = Analytics.adherence(snapshot, weeks: ReviewPrompt.adherenceWeeks(compact: compact),
                                         now: now, calendar: calendar)
        weeks = scored.count
        workouts = scored.first.map { first in
            snapshot.sessions.filter { $0.startedAt >= first.weekStart }.count
        } ?? 0
        // The short version leaves Health out.
        usesHealth = !compact && !ReviewPrompt.healthAverages(health, now: now, calendar: calendar).isEmpty
    }

    /// "6 workouts over 2 weeks", then Health when it was used.
    public var lines: [String] {
        var out = ["\(workouts) workout\(workouts == 1 ? "" : "s") over \(weeks) week\(weeks == 1 ? "" : "s")"]
        if usesHealth { out.append("Apple Health, this week vs last") }
        return out
    }
}
