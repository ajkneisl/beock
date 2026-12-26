import SwiftUI

/// Watch copy of the iOS Theme (the watch target can't see the app's file). The background stays
/// black, as watch screens do; ice blue controls, apricot for rest.
enum WatchTheme {
    static let accent = Color(red: 0.49, green: 0.72, blue: 1.0)
    static let accentFill = accent.opacity(0.20)
    static let onAccent = Color(red: 0.04, green: 0.08, blue: 0.15)
    static let timer = Color(red: 1.0, green: 0.76, blue: 0.50)
    static let violet = Color(red: 0.74, green: 0.67, blue: 1.0)
    static let positive = Color(red: 0.45, green: 0.84, blue: 0.67)
    static let caution = Color(red: 1.0, green: 0.58, blue: 0.45)
    static let raised = Color(red: 0.15, green: 0.19, blue: 0.27)
    static let heart = Color(red: 1.0, green: 0.52, blue: 0.62)
    static let energy = caution

    static let controlShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    static let smallShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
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

/// Big elapsed workout time, apricot while paused. Drops the hundredths in always-on.
struct ElapsedTimerText: View {
    var model: WatchSessionModel
    var size: CGFloat = 30
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        TimelineView(.animation(minimumInterval: isLuminanceReduced ? 1 : 1.0 / 30, paused: model.isPaused)) { context in
            Text(ElapsedFormat.string(model.elapsed(at: context.date), hundredths: !isLuminanceReduced))
                .font(.system(size: size, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(model.isPaused ? WatchTheme.timer : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

/// Top-left badge: workout glyph and "2/4" (set of total).
struct WorkoutBadge: View {
    var text: String
    var paused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: paused ? "pause.fill" : "figure.strengthtraining.traditional")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(WatchTheme.accent.opacity(0.25), in: WatchTheme.smallShape)
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .padding(.trailing, 6)
            }
        }
        .foregroundStyle(WatchTheme.accent)
        .padding(2)
        .background(WatchTheme.accent.opacity(0.16), in: .rect(cornerRadius: 10, style: .continuous))
    }
}
