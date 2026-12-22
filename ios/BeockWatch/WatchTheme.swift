import SwiftUI

/// Watch copy of the iOS Theme (the watch target can't see the app's file). Fitness custom
/// workout look: black canvas, volt green controls, yellow elapsed timer.
enum WatchTheme {
    static let volt = Color(red: 0.73, green: 0.98, blue: 0.10)
    static let timer = Color(red: 1.0, green: 0.90, blue: 0.13)
    static let voltFill = volt.opacity(0.22)
    static let raised = Color(white: 0.18)
    static let heart = Color(red: 1.0, green: 0.18, blue: 0.33)
    static let energy = Color(red: 0.98, green: 0.07, blue: 0.31)
}

enum ElapsedFormat {
    /// "16:04.03", or "1:02:03" past an hour.
    static func string(_ interval: TimeInterval, hundredths: Bool = true) -> String {
        let total = max(0, interval)
        let hours = Int(total) / 3600
        let minutes = (Int(total) % 3600) / 60
        let seconds = Int(total) % 60
        let centi = Int((total - floor(total)) * 100)
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return hundredths
            ? String(format: "%d:%02d.%02d", minutes, seconds, centi)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

extension Int {
    var watchClock: String { String(format: "%d:%02d", self / 60, self % 60) }
}

extension Double {
    var watchWeight: String { formatted(.number.precision(.fractionLength(0...1))) }
}

extension View {
    /// Double tap presses this button, on watchOS 11 and later. Older watches just tap it.
    @ViewBuilder
    func doubleTapAction() -> some View {
        if #available(watchOS 11, *) {
            handGestureShortcut(.primaryAction)
        } else {
            self
        }
    }
}

/// Big yellow elapsed workout time. Drops the hundredths in always-on.
struct ElapsedTimerText: View {
    var model: WatchSessionModel
    var size: CGFloat = 30
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        TimelineView(.animation(minimumInterval: isLuminanceReduced ? 1 : 1.0 / 30, paused: model.isPaused)) { context in
            Text(ElapsedFormat.string(model.elapsed(at: context.date), hundredths: !isLuminanceReduced))
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WatchTheme.timer.opacity(model.isPaused ? 0.5 : 1))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

/// Top-left capsule: workout glyph and "2/4" (set of total).
struct WorkoutCapsule: View {
    var text: String
    var paused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: paused ? "pause.fill" : "figure.strengthtraining.traditional")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(WatchTheme.volt.opacity(0.25), in: .circle)
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .padding(.trailing, 6)
            }
        }
        .foregroundStyle(WatchTheme.volt)
        .padding(2)
        .background(WatchTheme.volt.opacity(0.16), in: .capsule)
    }
}
