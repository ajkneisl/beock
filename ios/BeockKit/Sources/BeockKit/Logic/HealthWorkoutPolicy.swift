import Foundation

/// The rules for what Beock may write to Health, shared by the phone and the watch. A workout
/// covers the time you were actually lifting, never the hours a forgotten session sat open: it
/// starts shortly before the first set at the earliest, ends shortly after the last set at the
/// latest, and is never written when it would be longer than `maxDuration`.
public enum HealthWorkoutPolicy {
    /// Longer than any real strength session. Anything over this is refused outright.
    public static let maxDuration: TimeInterval = 4 * 3600
    /// Warm-up allowed before the first set, and cool-down after the last.
    public static let lead: TimeInterval = 10 * 60
    public static let trail: TimeInterval = 10 * 60
    /// A workout with nothing logged for this long is treated as abandoned and closed.
    public static let idleLimit: TimeInterval = 60 * 60

    /// The span to record, or nil when nothing should be written (no sets, or not a sane length).
    public static func window(startedAt: Date, endedAt: Date, setTimes: [Date], now: Date = .now) -> DateInterval? {
        guard let first = setTimes.min(), let last = setTimes.max() else { return nil }
        let start = max(startedAt, first.addingTimeInterval(-lead))
        let end = min(endedAt, last.addingTimeInterval(trail), now)
        guard end > start, end.timeIntervalSince(start) <= maxDuration else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// When the workout last saw activity: the last set, or the start if nothing was logged.
    public static func lastActivity(startedAt: Date, setTimes: [Date]) -> Date {
        max(startedAt, setTimes.max() ?? startedAt)
    }

    /// Open but untouched for longer than `idleLimit`.
    public static func isAbandoned(startedAt: Date, setTimes: [Date], now: Date = .now) -> Bool {
        now.timeIntervalSince(lastActivity(startedAt: startedAt, setTimes: setTimes)) > idleLimit
    }
}
