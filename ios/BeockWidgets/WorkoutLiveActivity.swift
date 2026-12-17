import ActivityKit
import SwiftUI
import WidgetKit

@main
struct BeockWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WorkoutLiveActivity()
    }
}

// Same values as the app's Theme (the extension can't see that file).
private enum Palette {
    static let volt = Color(red: 0.73, green: 0.98, blue: 0.10)
    static let timer = Color(red: 1.0, green: 0.90, blue: 0.13)
    static let voltFill = volt.opacity(0.22)
}

private let sessionURL = URL(string: "beock://session")

struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(Palette.volt)
                .widgetURL(sessionURL)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        TimerLabel(state: state, stale: stale)
                        TimerText(state: state, stale: stale)
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SetsLeft(state: state, size: 30, alignment: .trailing)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(state, stale: stale))
                                .font(.headline)
                                .lineLimit(1)
                            Text(subtitle(state, stale: stale))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if !state.finished && !state.allDone {
                            ValuePill(value: "\(state.reps)", unit: "reps")
                            ValuePill(value: weightValue(state), unit: state.weight > 0 ? "lb" : "")
                        }
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                // Sets left, with the mode as the icon: lifting or resting.
                HStack(spacing: 3) {
                    Image(systemName: state.showsRest(stale: stale) ? "timer" : "figure.strengthtraining.traditional")
                        .font(.system(size: 13, weight: .semibold))
                    Text(state.finished ? "✓" : "\(state.setsLeft)")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(Palette.volt)
            } compactTrailing: {
                TimerText(state: state, stale: stale)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .frame(maxWidth: 56)
            } minimal: {
                if state.showsRest(stale: stale) {
                    TimerText(state: state, stale: false)
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                } else {
                    Text(state.finished ? "✓" : "\(state.setsLeft)")
                        .font(.system(.body, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.volt)
                }
            }
            .widgetURL(sessionURL)
            .keylineTint(Palette.volt)
        }
    }

    private func title(_ state: WorkoutActivityAttributes.ContentState, stale: Bool) -> String {
        if state.finished { return "Workout Done" }
        if state.isResting { return stale ? "Next Set" : "Recovery" }
        return state.allDone ? "Finish" : state.exerciseName
    }

    private func subtitle(_ state: WorkoutActivityAttributes.ContentState, stale: Bool) -> String {
        if state.finished { return "\(state.setsDone) sets" }
        if state.isResting { return "Next: \(state.exerciseName) · \(state.weightText)" }
        if state.allDone { return "Every set logged" }
        return "Set \(state.setNumber) of \(state.setCount)" + (state.equipment.isEmpty ? "" : " · \(state.equipment)")
    }
}

private func weightValue(_ state: WorkoutActivityAttributes.ContentState) -> String {
    state.weight > 0 ? state.weight.formatted(.number.precision(.fractionLength(0...1))) : "BW"
}

// MARK: Lock Screen

private struct LockScreenView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>
    private var state: WorkoutActivityAttributes.ContentState { context.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The two numbers that matter mid-set: the clock and what's left.
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    TimerLabel(state: state, stale: context.isStale)
                    TimerText(state: state, stale: context.isStale)
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer(minLength: 8)
                SetsLeft(state: state, size: 44, alignment: .trailing)
            }

            HStack(alignment: .center, spacing: 10) {
                WorkoutGlyph(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(heading)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if !state.finished && !state.allDone && !state.isResting {
                    HStack(spacing: 6) {
                        ValuePill(value: "\(state.reps)", unit: "reps")
                        ValuePill(value: weightValue(state), unit: state.weight > 0 ? "lb" : "")
                    }
                }
            }

            SetProgress(done: state.setsDone, total: state.setsTotal)
        }
        .padding(16)
    }

    private var heading: String {
        if state.finished { return "Workout Done" }
        if state.isResting { return context.isStale ? "Next Set" : "Recovery" }
        return state.allDone ? "Finish" : state.exerciseName
    }

    private var detail: String {
        if state.finished { return "\(context.attributes.dayName) · \(state.setsDone) sets" }
        if state.isResting { return "Next: \(state.exerciseName) · \(state.weightText)" }
        if state.allDone { return context.attributes.dayName }
        return "Set \(state.setNumber) of \(state.setCount)" + (state.equipment.isEmpty ? "" : " · \(state.equipment)")
    }
}

// MARK: Pieces

private struct WorkoutGlyph: View {
    var size: CGFloat

    var body: some View {
        Image(systemName: "figure.strengthtraining.traditional")
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(Palette.volt)
            .frame(width: size, height: size)
            .background(Palette.voltFill, in: .circle)
    }
}

/// "REST LEFT" over the countdown, "ELAPSED" over workout time, "PAUSED" while paused.
private struct TimerLabel: View {
    let state: WorkoutActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.secondary)
    }

    private var text: String {
        if state.finished { return "TOTAL TIME" }
        if state.pausedAt != nil { return "PAUSED" }
        return state.showsRest(stale: stale) ? "REST LEFT" : "ELAPSED"
    }
}

/// The big sets-left number with its label.
private struct SetsLeft: View {
    let state: WorkoutActivityAttributes.ContentState
    var size: CGFloat
    var alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(state.finished ? "SETS" : state.setsLeft == 1 ? "SET LEFT" : "SETS LEFT")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
            Text("\(state.finished ? state.setsDone : state.setsLeft)")
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.volt)
                .lineLimit(1)
        }
    }
}

/// Rest countdown while resting, otherwise active workout time. Both freeze while paused.
private struct TimerText: View {
    let state: WorkoutActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        Group {
            if state.finished {
                Text(Duration.seconds(max(0, (state.pausedAt ?? .now).timeIntervalSince(state.elapsedStart)))
                    .formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1))))
            } else if state.showsRest(stale: stale), let start = state.restStart, let end = state.restEnd, end > start {
                Text(timerInterval: start...end, pauseTime: state.pausedAt, countsDown: true, showsHours: false)
            } else {
                Text(timerInterval: state.elapsedStart...Date.distantFuture, pauseTime: state.pausedAt, countsDown: false)
            }
        }
        .monospacedDigit()
        .foregroundStyle(state.pausedAt != nil && !state.finished ? Palette.timer.opacity(0.5) : Palette.timer)
    }
}

private struct ValuePill: View {
    var value: String
    var unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
            if !unit.isEmpty {
                Text(unit.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(Palette.volt)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Palette.voltFill, in: .capsule)
    }
}

/// The Fitness-style bar: done sets in volt, the rest dim.
private struct SetProgress: View {
    var done: Int
    var total: Int

    var body: some View {
        GeometryReader { proxy in
            let fraction = total > 0 ? min(1, CGFloat(done) / CGFloat(total)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.volt.opacity(0.18))
                Capsule().fill(Palette.volt).frame(width: max(6, proxy.size.width * fraction))
            }
        }
        .frame(height: 6)
    }
}
