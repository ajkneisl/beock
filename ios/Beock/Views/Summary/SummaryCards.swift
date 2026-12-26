import BeockKit
import SwiftData
import SwiftUI

// MARK: - This week

/// Sessions and sets against the plan, which days are done or behind, and how last week ended.
struct WeekCard: View {
    var summary: TrainingSummary

    private var sessionTint: Color { Theme.accent }
    private var setTint: Color { Theme.violet }

    var body: some View {
        let sessionProgress = Double(summary.doneSessions) / Double(max(summary.plannedSessions, 1))
        let setProgress = Double(summary.setsThisWeek) / Double(max(summary.plannedSets, 1))

        Card {
            CardLabel(title: "This Week", tint: sessionTint, trailing: daysLeft, chevron: false)

            HStack(spacing: 16) {
                ProgressColumn(tint: sessionTint, value: "\(summary.doneSessions)/\(summary.plannedSessions)",
                               unit: "sessions", progress: sessionProgress)
                ProgressColumn(tint: setTint, value: "\(summary.setsThisWeek)/\(summary.plannedSets)",
                               unit: "sets", progress: setProgress)
            }

            DayDots(entries: summary.week?.entries ?? [])

            if let note {
                Text(note.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(note.tint)
            }
            if let last = summary.lastWeek {
                Divider().overlay(Theme.hairline)
                LastWeekRow(week: last)
            }
        }
    }

    /// "3 days left", while there is something left to do.
    private var daysLeft: String? {
        guard let week = summary.week, !week.remaining.isEmpty, week.daysLeft > 0 else { return nil }
        return "\(week.daysLeft) day\(week.daysLeft == 1 ? "" : "s") left"
    }

    /// Only when the week needs attention: the workouts no longer fit, or one is behind.
    private var note: (text: String, tint: Color)? {
        guard let week = summary.week else { return nil }
        if week.isShortOnDays {
            let count = week.remaining.count
            let days = week.daysLeft == 0 ? ", no days left" : " for \(week.daysLeft) day\(week.daysLeft == 1 ? "" : "s")"
            return ("\(count) workout\(count == 1 ? "" : "s") left\(days)", Theme.caution)
        }
        guard !week.behind.isEmpty else { return nil }
        return ("Behind on \(week.behind.map(\.dayName).formatted(.list(type: .and)))", Theme.timer)
    }
}

/// "Last Week 2/3        Missed Legs"
private struct LastWeekRow: View {
    var week: WeekAdherence

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Last Week")
                .foregroundStyle(.secondary)
            Text("\(week.doneCount)/\(week.entries.count)")
                .fontWeight(.semibold)
                .monospacedDigit()
            Spacer(minLength: 8)
            Text(week.skipped.isEmpty
                ? "All done" : "Missed \(week.skipped.map(\.dayName).formatted(.list(type: .and)))")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.subheadline)
    }
}

/// "3/5 SESSIONS" over its bar.
private struct ProgressColumn: View {
    var tint: Color
    var value: String
    var unit: String
    var progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                Text(unit.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            ProgressBar(progress: progress, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                        .foregroundStyle(entry.status == .done ? Theme.accent : entry.status.tint)
                    Text(entry.dayName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(entry.dayName), \(entry.status.label)")
            }
        }
    }
}

// MARK: - Strength

/// The most trained lifts: top weight, change over four weeks, and a trend line.
struct StrengthCard: View {
    var summary: TrainingSummary

    private let tint = Theme.timer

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
                                        .font(.title3.weight(.semibold))
                                        .monospacedDigit()
                                    Text("LB")
                                        .font(.caption.weight(.semibold))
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
        .foregroundStyle(flat ? Color.secondary : (up ? Theme.positive : Theme.caution))
    }
}

// MARK: - Health

/// Shown until there is Health data for the pills at the top.
struct ConnectHealthCard: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health

    var body: some View {
        Card {
            CardLabel(title: "Health", systemImage: "heart.fill", tint: Theme.rose, chevron: false)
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
                    .background(Theme.rose.opacity(0.18), in: Theme.controlShape)
                    .foregroundStyle(Theme.rose)
            }
            .buttonStyle(.plain)
            .disabled(!health.isAvailable)
        }
    }
}
