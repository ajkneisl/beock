import SwiftUI

// Shared look, modeled on Apple Health (summary cards) and Fitness custom workouts (session).
// Keep copy short everywhere: numbers first, one short line of text at most.

enum Theme {
    /// Workout accent: the Fitness "volt" green used for the progress bar, pills and the next button.
    static let volt = Color(red: 0.73, green: 0.98, blue: 0.10)
    /// Elapsed-time yellow from the Fitness workout bar.
    static let timer = Color(red: 1.0, green: 0.90, blue: 0.13)
    /// Fill behind volt pills and buttons.
    static let voltFill = volt.opacity(0.22)
    /// Card background on the black Health-style canvas.
    static let card = Color(white: 0.11)
    /// Raised control background inside a card (pause button, chips).
    static let raised = Color(white: 0.18)

    static let cardRadius: CGFloat = 24
    static let pillRadius: CGFloat = 16
}

/// "10 REPS", "135 LBS": a big rounded number with a small uppercase unit, as in Fitness.
struct ValueUnit: View {
    var value: String
    var unit: String
    var size: CGFloat = 34
    var tint: Color = Theme.volt

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(unit.uppercased())
                .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(tint)
    }
}

/// Elapsed time as "16:04.03" or "1:02:03" in the Fitness timer style.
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
    /// Health-style card: dark rounded panel, full width.
    func themeCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}
