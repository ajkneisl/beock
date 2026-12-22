import BeockKit
import SwiftData
import SwiftUI

// MARK: - This week

/// Sessions and sets against the plan, and which days are done.
struct WeekCard: View {
    var summary: TrainingSummary

    private var sessionTint: Color { Theme.volt }
    private var setTint: Color { .cyan }

    var body: some View {
        let sessionProgress = Double(summary.doneSessions) / Double(max(summary.plannedSessions, 1))
        let setProgress = Double(summary.setsThisWeek) / Double(max(summary.plannedSets, 1))

        Card {
            CardLabel(title: "This Week", tint: sessionTint, chevron: false)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    RingRow(tint: sessionTint, value: "\(summary.doneSessions)/\(summary.plannedSessions)", unit: "sessions")
                    RingRow(tint: setTint, value: "\(summary.setsThisWeek)/\(summary.plannedSets)", unit: "sets")
                }
                Spacer(minLength: 12)
                RingStack(rings: [(sessionProgress, sessionTint), (setProgress, setTint)],
                          lineWidth: 11, gap: 2)
                    .frame(width: 76, height: 76)
            }

            DayDots(entries: summary.week?.entries ?? [])
        }
    }
}

private struct RingRow: View {
    var tint: Color
    var value: String
    var unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(tint).frame(width: 9, height: 9)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text(unit.uppercased())
                    .font(.system(.caption, design: .rounded).weight(.bold))
            }
            .foregroundStyle(tint)
        }
    }
}

private struct DayDots: View {
    var entries: [WeekAdherence.Entry]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(entries) { entry in
                VStack(spacing: 4) {
                    Image(systemName: entry.status.symbol)
                        .font(.title3)
                        .foregroundStyle(entry.status == .done ? Theme.volt : entry.status.tint)
                    Text(entry.dayName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Strength

/// The most trained lifts: top weight, change over four weeks, and a trend line.
struct StrengthCard: View {
    var summary: TrainingSummary

    private let tint = Color.orange

    var body: some View {
        Card {
            CardLabel(title: "Strength", tint: tint, trailing: "vs 4 weeks ago", chevron: false)

            VStack(spacing: 14) {
                ForEach(summary.lifts) { lift in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lift.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text(lift.current.weightString)
                                        .font(.system(.title3, design: .rounded).weight(.semibold))
                                        .monospacedDigit()
                                    Text("LB")
                                        .font(.system(.caption, design: .rounded).weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                if let change = lift.change {
                                    ChangeBadge(change: change)
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        if lift.points.count > 1 {
                            Sparkline(points: lift.points, tint: tint)
                                .frame(width: 96, height: 34)
                        }
                    }
                }
            }
        }
    }
}

private struct ChangeBadge: View {
    var change: Double

    var body: some View {
        let up = change > 0
        let flat = change == 0
        HStack(spacing: 2) {
            if !flat {
                Image(systemName: up ? "arrow.up" : "arrow.down").font(.caption2.weight(.bold))
            }
            Text(flat ? "Same" : abs(change).weightString)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(flat ? Color.secondary : (up ? Color.green : Color.red))
    }
}

// MARK: - Health

/// Shown until there is Health data for the pills at the top.
struct ConnectHealthCard: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health

    var body: some View {
        Card {
            CardLabel(title: "Health", systemImage: "heart.fill", tint: .pink, chevron: false)
            Text("See heart rate, activity and weight at the top.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                Task {
                    await health.requestAuthorization()
                    await health.refresh(context: context)
                }
            } label: {
                Text("Connect Health")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.pink.opacity(0.2), in: .capsule)
                    .foregroundStyle(.pink)
            }
            .buttonStyle(.plain)
            .disabled(!health.isAvailable)
        }
    }
}
