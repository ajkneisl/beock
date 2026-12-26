import BeockKit
import SwiftUI

// Formatting and small views shared by the Train, History and Week tabs.

enum PlanFormat {
    /// Rough session length: about 45 s of work per set plus the slot's rest, rounded to 5 min.
    static func minutes(_ day: PlanDay) -> Int {
        let seconds = day.activeSlots.reduce(0) { $0 + $1.sets * (45 + $1.restSeconds) }
        guard seconds > 0 else { return 0 }
        return max(5, Int((Double(seconds) / 300).rounded()) * 5)
    }

    /// "205 lb", or nil before the first log or target.
    static func weight(_ slot: PlanSlot) -> String? {
        slot.currentWeight.map { "\($0.weightString) lb" }
    }

    /// "4 × 6–10 · 205 lb"
    static func line(_ slot: PlanSlot) -> String {
        [slot.targetLabel, weight(slot)].compactMap { $0 }.joined(separator: " · ")
    }

    static func isReady(_ slot: PlanSlot) -> Bool {
        slot.advice().isIncrease
    }

    static func volume(_ session: WorkoutSession) -> Double {
        session.sets.reduce(0) { $0 + $1.weight * Double($1.reps ?? 0) }
    }

    static func minutes(_ session: WorkoutSession) -> Int? {
        session.endedAt.map { max(0, Int($0.timeIntervalSince(session.startedAt) / 60)) }
    }

    /// False for sessions imported from the old note: it had no times, so they were all saved as
    /// noon plus exactly one hour.
    static func hasStartTime(_ session: WorkoutSession) -> Bool {
        session.endedAt?.timeIntervalSince(session.startedAt) != 3600
    }

    /// "Sat, Dec 26 · 5:42 PM", or just the date when the start time isn't known.
    static func when(_ session: WorkoutSession) -> String {
        let date = session.startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        guard hasStartTime(session) else { return date }
        return "\(date) · \(session.startedAt.formatted(date: .omitted, time: .shortened))"
    }

    /// 9450 -> "9,450", 12_300 -> "12.3K"
    static func compact(_ value: Double) -> String {
        if value >= 10_000 {
            return (value / 1000).formatted(.number.precision(.fractionLength(0...1))) + "K"
        }
        return value.formatted(.number.precision(.fractionLength(0)))
    }
}

/// Small gray caption over a big number.
struct TrainStat: View {
    var label: String
    var value: String
    var unit: String = ""
    var tint: Color = .primary
    var size: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ValueUnit(value: value, unit: unit, size: size, tint: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tinted category label with a chevron: "Push >".
struct TrainCardLabel: View {
    var title: String
    var tint: Color = Theme.accent
    var chevron = true

    var body: some View {
        HStack(spacing: 3) {
            Text(title)
            if chevron {
                Image(systemName: "chevron.right").font(.caption.weight(.bold))
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(tint)
    }
}

/// Solid accent button: the main action on a screen.
struct AccentButtonStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 7 : 14)
            .frame(maxWidth: compact ? nil : .infinity)
            .background(Theme.accent, in: compact ? Theme.smallShape : Theme.controlShape)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Small accent arrow shown next to a lift that is ready to go up.
struct ReadyArrow: View {
    var body: some View {
        Image(systemName: "arrow.up.circle.fill")
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Ready to go up")
    }
}

extension View {
    /// List row that shows a Theme card with gaps between rows.
    func cardRow() -> some View {
        self
            .themeCard()
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }
}
