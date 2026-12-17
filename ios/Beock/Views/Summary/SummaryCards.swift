import BeockKit
import SwiftData
import SwiftUI

// MARK: - This week

struct WeekCard: View {
    var summary: TrainingSummary

    private var sessionTint: Color { Theme.volt }
    private var setTint: Color { .cyan }
    private var volumeTint: Color { Color(red: 1, green: 0.22, blue: 0.37) }

    private var volumeTarget: Double { summary.volumeLastWeek }

    var body: some View {
        let sessionProgress = Double(summary.doneSessions) / Double(max(summary.plannedSessions, 1))
        let setProgress = Double(summary.setsThisWeek) / Double(max(summary.plannedSets, 1))
        let volumeProgress = volumeTarget > 0 ? summary.volumeThisWeek / volumeTarget : (summary.volumeThisWeek > 0 ? 1 : 0)

        Card {
            CardLabel(title: "This Week", tint: sessionTint, chevron: false)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    RingRow(tint: sessionTint, value: "\(summary.doneSessions)/\(summary.plannedSessions)", unit: "sessions")
                    RingRow(tint: setTint, value: "\(summary.setsThisWeek)/\(summary.plannedSets)", unit: "sets")
                    RingRow(tint: volumeTint,
                            value: volumeTarget > 0
                                ? "\(summary.volumeThisWeek.compact)/\(volumeTarget.compact)"
                                : summary.volumeThisWeek.compact,
                            unit: "lb")
                }
                Spacer(minLength: 12)
                RingStack(rings: [(sessionProgress, sessionTint), (setProgress, setTint), (volumeProgress, volumeTint)],
                          lineWidth: 11, gap: 2)
                    .frame(width: 96, height: 96)
            }

            DayDots(entries: summary.week?.entries ?? [])

            Divider().overlay(Color.white.opacity(0.08))

            HStack(alignment: .top) {
                StatCell(title: "Volume", value: summary.volumeThisWeek.formatted(.number.precision(.fractionLength(0))),
                         unit: "lb",
                         detail: summary.volumeLastWeek > 0 ? "Last week: \(summary.volumeLastWeek.formatted(.number.precision(.fractionLength(0))))" : nil)
                StatCell(title: "Time", value: Self.duration(summary.minutesThisWeek),
                         detail: summary.sessionsThisWeek > 0
                            ? "Avg: \(summary.minutesThisWeek / summary.sessionsThisWeek) min"
                            : nil)
            }

            if let line = footer {
                Text(line).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: String? {
        let left = summary.plannedSessions - summary.doneSessions
        if left <= 0 { return "Every session is done." }
        if summary.volumeLastWeek > 0, summary.volumeThisWeek > summary.volumeLastWeek {
            return "Volume is already past last week."
        }
        return nil
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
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

struct StrengthCard: View {
    var summary: TrainingSummary

    private let tint = Color.orange

    var body: some View {
        Card {
            CardLabel(title: "Strength", tint: tint,
                      trailing: summary.readyCount > 0 ? "\(summary.readyCount) ready to go up" : nil, chevron: false)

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
            Text("Change since 4 weeks ago.")
                .font(.footnote)
                .foregroundStyle(.secondary)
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

struct HealthCards: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health

    var body: some View {
        let resting = MetricStats(health.series[.restingHeartRate])
        let hrv = MetricStats(health.series[.heartRateVariability])
        let steps = MetricStats(health.series[.steps])
        let energy = MetricStats(health.series[.activeEnergy])
        let vo2 = MetricStats(health.series[.vo2Max])
        let weight = MetricStats(health.series[.bodyMass])

        if resting == nil, hrv == nil, steps == nil, energy == nil, weight == nil {
            ConnectHealthCard()
        } else {
            if resting != nil || hrv != nil { HeartCard(resting: resting, hrv: hrv) }
            if steps != nil || energy != nil { ActivityCard(steps: steps, energy: energy, vo2: vo2) }
            if let weight { WeightCard(stats: weight) }
        }
    }
}

private struct HeartCard: View {
    var resting: MetricStats?
    var hrv: MetricStats?
    private let tint = HealthMetric.restingHeartRate.tint

    var body: some View {
        NavigationLink(value: resting != nil ? HealthMetric.restingHeartRate : .heartRateVariability) {
            Card {
                CardLabel(title: "Heart", tint: tint, trailing: (resting ?? hrv)?.dayLabel)
                HStack(alignment: .bottom) {
                    if let resting {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Resting").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            ValueUnit(value: HealthMetric.restingHeartRate.format(resting.latest.value),
                                      unit: "bpm", size: 30, tint: .primary)
                        }
                        Spacer(minLength: 12)
                        if resting.points.count > 1 {
                            Sparkline(points: resting.points, tint: tint).frame(width: 110, height: 40)
                        }
                    }
                }
                HStack(alignment: .top) {
                    if let resting {
                        StatCell(title: "Resting Avg", value: resting.average.map(HealthMetric.restingHeartRate.format) ?? "--",
                                 unit: "bpm")
                    }
                    if let hrv {
                        StatCell(title: "HRV", value: HealthMetric.heartRateVariability.format(hrv.latest.value), unit: "ms",
                                 detail: hrv.average.map { "Avg: \(HealthMetric.heartRateVariability.format($0))" })
                    }
                }
                if let line = footer { CardFooter(text: line) }
            }
        }
        .buttonStyle(.plain)
    }

    private var footer: String? {
        guard let resting, let avg = resting.average else { return nil }
        let diff = resting.latest.value - avg
        if diff <= -2 { return "Resting heart rate is below your average." }
        if diff >= 3 { return "Resting heart rate is above your average." }
        return nil
    }
}

private struct ActivityCard: View {
    var steps: MetricStats?
    var energy: MetricStats?
    var vo2: MetricStats?
    private let tint = HealthMetric.activeEnergy.tint

    var body: some View {
        NavigationLink(value: steps != nil ? HealthMetric.steps : .activeEnergy) {
            Card {
                CardLabel(title: "Activity", tint: tint, trailing: (steps ?? energy)?.dayLabel)
                if let steps {
                    HStack(alignment: .center) {
                        ValueUnit(value: HealthMetric.steps.format(steps.latest.value), unit: "steps", size: 30, tint: .primary)
                        Spacer()
                        if let avg = steps.average, avg > 0 {
                            ProgressRing(progress: steps.latest.value / avg, tint: HealthMetric.steps.tint, lineWidth: 8)
                                .frame(width: 48, height: 48)
                        }
                    }
                }
                HStack(alignment: .top) {
                    if let steps {
                        StatCell(title: "Steps Avg", value: steps.average.map(HealthMetric.steps.format) ?? "--")
                    }
                    if let energy {
                        StatCell(title: "Active Energy", value: HealthMetric.activeEnergy.format(energy.latest.value), unit: "cal",
                                 detail: energy.average.map { "Avg: \(HealthMetric.activeEnergy.format($0))" })
                    }
                }
                if let vo2 {
                    StatCell(title: "Cardio Fitness", value: HealthMetric.vo2Max.format(vo2.latest.value), unit: "VO₂ max")
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct WeightCard: View {
    var stats: MetricStats
    private let metric = HealthMetric.bodyMass

    var body: some View {
        NavigationLink(value: metric) {
            Card {
                CardLabel(title: "Body Weight", tint: metric.tint, trailing: stats.dayLabel)
                HStack(alignment: .bottom) {
                    ValueUnit(value: metric.format(stats.latest.value), unit: "lb", size: 30, tint: .primary)
                    Spacer(minLength: 12)
                    if stats.points.count > 1 {
                        Sparkline(points: stats.points, tint: metric.tint).frame(width: 110, height: 40)
                    }
                }
                HStack(alignment: .top) {
                    StatCell(title: "30-Day Change",
                             value: stats.monthChange.map { ($0 > 0 ? "+" : "") + metric.format($0) } ?? "--",
                             unit: "lb")
                    StatCell(title: "30-Day Avg", value: stats.average.map(metric.format) ?? "--", unit: "lb")
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct CardFooter: View {
    var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(Color.white.opacity(0.08))
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct ConnectHealthCard: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health

    var body: some View {
        Card {
            CardLabel(title: "Health", systemImage: "heart.fill", tint: .pink, chevron: false)
            Text("See heart rate, activity and weight here.")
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

private extension Double {
    /// 18450 -> "18.5k", 950 -> "950".
    var compact: String {
        self >= 1000
            ? (self / 1000).formatted(.number.precision(.fractionLength(0...1))) + "k"
            : formatted(.number.precision(.fractionLength(0)))
    }
}
