import BeockKit
import SwiftUI

/// Numbers for the end-of-workout card.
struct SessionSummary {
    struct Lift: Identifiable {
        var id: UUID
        var name: String
        var from: Double
        var to: Double
        var isRecord: Bool
    }

    var title: String
    var duration: TimeInterval
    var sets: Int
    var volume: Double
    var lifts: [Lift]

    var records: Int { lifts.filter(\.isRecord).count }

    init(session: WorkoutSession, slots: [PlanSlot], duration: TimeInterval) {
        title = session.day?.name ?? "Workout"
        self.duration = duration
        sets = session.sets.count
        volume = session.sets.reduce(0) { $0 + $1.weight * Double($1.reps ?? 0) }
        lifts = slots.compactMap { slot in
            guard let top = session.sets(for: slot).map(\.weight).max() else { return nil }
            let earlier = slot.logs.filter { $0.session != nil && $0.session?.id != session.id }
            guard let best = earlier.map(\.weight).max() else { return nil }
            let last = slot.lastSessionSets(excluding: session)?.map(\.weight).max() ?? best
            guard top > last || top > best else { return nil }
            return Lift(id: slot.id, name: slot.displayName, from: last, to: top, isRecord: top > best)
        }
    }
}

struct SessionSummaryView: View {
    var summary: SessionSummary
    /// Set when this workout was finished here: offers the 1-10 effort rating, saved on Done.
    var onEffort: ((Int) -> Void)?
    var onDone: () -> Void

    @State private var effort: Int?

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Done")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Text(summary.title)
                            .font(.system(size: 34, weight: .bold))
                    }
                    .padding(.top, 24)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                        tile("Time", ElapsedFormat.string(summary.duration, hundredths: false), "", .primary)
                        tile("Sets", "\(summary.sets)", "", Theme.accent)
                        tile("Volume", summary.volume.formatted(.number.precision(.fractionLength(0))), "lb", Theme.accent)
                        tile("PRs", "\(summary.records)", "", Theme.accent)
                    }

                    if !summary.lifts.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(summary.lifts) { lift in
                                HStack(spacing: 8) {
                                    Text(lift.name)
                                        .font(.headline)
                                        .lineLimit(1)
                                    if lift.isRecord {
                                        SessionTag(text: "PR", tint: Theme.timer)
                                    }
                                    Spacer(minLength: 8)
                                    Text("\(lift.from.weightString) → \(lift.to.weightString)")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "arrow.up")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(Theme.accent)
                                }
                                .frame(minHeight: 48)
                                if lift.id != summary.lifts.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .themeCard(padding: 16)
                    }

                    if onEffort != nil {
                        EffortPicker(score: $effort)
                    }
                }
                .padding(.horizontal, 20)
            }

            Button {
                if let effort { onEffort?(effort) }
                onDone()
            } label: {
                Text("Done")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .background(Theme.accent, in: Theme.controlShape)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    /// "How hard was it?" with ten taps, like the Workout app's effort rating.
    private struct EffortPicker: View {
        @Binding var score: Int?

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Effort")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(score.map { "\($0) · \(WorkoutEffort.label($0))" } ?? "How hard was it?")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(score == nil ? .secondary : tint(score!))
                }
                HStack(spacing: 4) {
                    ForEach(1...10, id: \.self) { value in
                        Button { score = score == value ? nil : value } label: {
                            Text("\(value)")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle((score ?? 0) >= value ? Theme.onAccent : .secondary)
                                .background((score ?? 0) >= value ? tint(score!) : Theme.raised,
                                            in: .rect(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Effort \(value), \(WorkoutEffort.label(value))")
                    }
                }
                Text("Saved to Health with the workout. Optional.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .themeCard(padding: 16)
            .sensoryFeedback(.selection, trigger: score)
        }

        private func tint(_ score: Int) -> Color {
            switch score {
            case ...3: Theme.positive
            case 4...6: Theme.accent
            case 7...8: Theme.caution
            default: .red
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ unit: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ValueUnit(value: value, unit: unit, size: 32, tint: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .themeCard(padding: 16)
    }
}
