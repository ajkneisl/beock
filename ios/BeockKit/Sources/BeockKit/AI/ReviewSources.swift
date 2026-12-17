import Foundation

/// What a weekly review was built from, in plain words, so it's clear where every claim comes
/// from. Matches exactly what `ReviewPrompt.userMessage` sends.
public struct ReviewSources: Sendable, Hashable {
    /// Monday of the week the account was created, where attendance starts.
    public var countingFrom: Date?
    public var weeksScored: Int
    /// Workouts logged since `countingFrom`, and older ones (imported from the note).
    public var workouts: Int
    public var olderWorkouts: Int
    public var planDays: Int
    public var healthMetrics: [HealthMetric]

    public init(snapshot: TrainingSnapshot, health: HealthSeries, compact: Bool, now: Date = .now,
                calendar: Calendar = .beock) {
        countingFrom = snapshot.countingSince.map { calendar.weekStart(for: $0) }
        weeksScored = Analytics.adherence(snapshot, weeks: ReviewPrompt.adherenceWeeks(compact: compact),
                                          now: now, calendar: calendar).count
        let from = countingFrom
        workouts = snapshot.sessions.filter { session in from.map { session.startedAt >= $0 } ?? true }.count
        olderWorkouts = snapshot.sessions.count - workouts
        planDays = snapshot.days.count
        healthMetrics = ReviewPrompt.healthAverages(health, now: now, calendar: calendar).map(\.metric)
    }

    /// One short line each: attendance, workouts, health.
    public var lines: [String] {
        let date = Date.FormatStyle.dateTime.month(.abbreviated).day()
        var out: [String] = []
        let weeks = "\(weeksScored) week\(weeksScored == 1 ? "" : "s")"
        if let countingFrom {
            out.append("Attendance: \(weeks), from \(countingFrom.formatted(date)), the week you joined. Earlier weeks don't count.")
        } else {
            out.append("Attendance: the last \(weeks).")
        }
        var logged = "Workouts: \(workouts) logged in Beock"
        if olderWorkouts > 0 {
            logged += ", plus \(olderWorkouts) older from your notes (used for strength trends only)"
        }
        out.append(logged + ".")
        out.append(healthMetrics.isEmpty
            ? "Health: none."
            : "Health: " + healthMetrics.map(\.label).joined(separator: ", ") + ", this week vs last.")
        return out
    }
}
