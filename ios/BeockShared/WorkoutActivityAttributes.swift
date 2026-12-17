import ActivityKit
import Foundation

/// The workout Live Activity, shared by the app (which starts and updates it) and the widget
/// extension (which draws it). Timers are dates, so the system animates them without updates.
nonisolated struct WorkoutActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        var exerciseName: String
        var equipment: String
        /// The set being done next, 1-based.
        var setNumber: Int
        var setCount: Int
        var reps: Int
        var weight: Double
        var perSide: Bool
        var setsDone: Int
        var setsTotal: Int
        /// Workout start shifted forward by paused time, so `elapsedStart...` counts active time.
        var elapsedStart: Date
        /// Set while resting: the countdown runs from `restStart` to `restEnd`.
        var restStart: Date?
        var restEnd: Date?
        /// Set while the workout is paused; freezes both timers.
        var pausedAt: Date?
        /// "Next: Recovery 1:30", "Next: Deadlift", "Next: Finish".
        var next: String
        /// Every set logged; the activity shows "Finish".
        var allDone: Bool = false
        /// Shown after the workout ends: total sets and active duration.
        var finished: Bool = false

        var isResting: Bool { restEnd != nil && !finished }

        /// Rest countdown on screen. Once the rest is over (the activity goes stale) the timer
        /// switches to workout time, since the app may be asleep and unable to update it.
        func showsRest(stale: Bool) -> Bool { isResting && !stale }

        var setsLeft: Int { max(0, setsTotal - setsDone) }

        var weightText: String {
            let number = weight.formatted(.number.precision(.fractionLength(0...1)))
            return weight > 0 ? "\(number) lb" + (perSide ? " /side" : "") : "Bodyweight"
        }
    }

    var sessionID: String
    var dayName: String
}
