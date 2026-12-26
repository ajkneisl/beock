import SwiftUI

// Shared look: slate cards on deep ink blue, ice blue for actions, apricot for rest.
// WatchTheme and the widget's Palette hold copies of these colors; change them together.
// Keep copy short everywhere: numbers first, one short line of text at most.

enum Theme {
    /// Ice blue: main buttons, progress and anything tappable. Same value as AccentColor.
    static let accent = Color(red: 0.49, green: 0.72, blue: 1.0)
    /// Fill behind accent-tinted buttons and the current set.
    static let accentFill = accent.opacity(0.16)
    /// Text and icons on a solid accent fill.
    static let onAccent = Color(red: 0.04, green: 0.08, blue: 0.15)
    /// Apricot: the rest countdown, paused state and records.
    static let timer = Color(red: 1.0, green: 0.76, blue: 0.50)
    /// Secondary series: set counts, supersets and the review.
    static let violet = Color(red: 0.74, green: 0.67, blue: 1.0)
    static let positive = Color(red: 0.45, green: 0.84, blue: 0.67)
    static let caution = Color(red: 1.0, green: 0.58, blue: 0.45)
    static let rose = Color(red: 1.0, green: 0.52, blue: 0.62)

    /// Screen background.
    static let canvas = Color(red: 0.04, green: 0.06, blue: 0.10)
    static let card = Color(red: 0.09, green: 0.12, blue: 0.18)
    /// Raised control background inside a card (pause button, chips).
    static let raised = Color(red: 0.15, green: 0.19, blue: 0.27)
    /// Thin edge around cards.
    static let hairline = Color.white.opacity(0.07)

    static let cardRadius: CGFloat = 16
    static let pillRadius: CGFloat = 12

    static let cardShape = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
    /// Buttons and other controls.
    static let controlShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    /// Small buttons.
    static let smallShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    static let tagShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
}

/// "10 REPS", "135 LBS": a big number with a small uppercase unit.
struct ValueUnit: View {
    var value: String
    var unit: String
    var size: CGFloat = 34
    var tint: Color = Theme.accent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: size, weight: .semibold))
                .monospacedDigit()
            Text(unit.uppercased())
                .font(.system(size: size * 0.42, weight: .semibold))
        }
        .foregroundStyle(tint)
    }
}

/// Elapsed time as "16:04.03" or "1:02:03".
enum ElapsedFormat {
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

extension View {
    /// Slate panel with a thin edge.
    func cardBackground() -> some View {
        background(Theme.card, in: Theme.cardShape)
            .overlay { Theme.cardShape.strokeBorder(Theme.hairline) }
    }

    /// Full-width card.
    func themeCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
    }
}
