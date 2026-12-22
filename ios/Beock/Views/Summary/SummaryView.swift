import BeockKit
import SwiftData
import SwiftUI

/// Home, modeled on the Health app's Summary: metric chips, today's workout as the title, one
/// suggestion for next week, then this week and strength.
struct SummaryView: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health

    @Query(sort: \PlanDay.order) private var days: [PlanDay]
    @Query(sort: \WorkoutSession.startedAt) private var sessions: [WorkoutSession]
    @State private var summary = TrainingSummary()
    @State private var showSettings = false

    /// Changes whenever the training data the feed depends on changes.
    private var dataKey: [AnyHashable] {
        let last = sessions.last
        return [
            sessions.count, last?.id, last?.endedAt, last?.sets.count,
            days.count, days.map(\.updatedAt).max(),
            Calendar.beock.startOfDay(for: .now),
        ]
    }

    private var activeSession: WorkoutSession? { sessions.last(where: \.isActive) }
    private var nextDay: PlanDay? { days.first { $0.id == summary.nextDayID } }

    var body: some View {
        let active = activeSession
        let next = nextDay
        let today = summary.today(nextDayName: next?.name, active: active)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SummaryChips(summary: summary)
                        .padding(.horizontal, -16)

                    DayTitle(title: today.title, detail: today.detail, action: today.action,
                             active: active, next: next) { showSettings = true }
                        .padding(.top, 2)
                        .padding(.bottom, 4)

                    ReviewSuggestion()

                    if summary.hasPlan, summary.plannedSessions > 0 {
                        WeekCard(summary: summary)
                    }
                    if !summary.lifts.isEmpty {
                        StrengthCard(summary: summary)
                    }

                    if !HealthMetric.summaryPills.contains(where: { health.series[$0]?.isEmpty == false }) {
                        ConnectHealthCard()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .background(Color.black.ignoresSafeArea())
            // No title: the values and the review are the top of the screen.
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) { SettingsView() }
            .refreshable {
                await health.refresh(context: context)
                reload()
            }
        }
        .onAppear(perform: reload)
        .onChange(of: dataKey) { reload() }
    }

    private func reload() {
        summary = TrainingSummary.build(days: days, context: context)
    }
}

// MARK: - Today

/// "Pull Today" in large type, one line about it, and Start or Resume. Settings in the corner.
private struct DayTitle: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    var title: String
    var detail: String
    var action: TrainingSummary.DayAction?
    var active: WorkoutSession?
    var next: PlanDay?
    var onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.largeTitle.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text(detail)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(action: onSettings) {
                    Image(systemName: "person.crop.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
            if let button {
                Button(action: button.run) {
                    Label(button.title, systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(.black)
                        .background(Theme.volt, in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
    }

    private var button: (title: String, run: () -> Void)? {
        switch action {
        case .resume:
            guard let active else { return nil }
            return ("Resume", { appState.activeSession = active })
        case .start:
            guard let next else { return nil }
            return ("Start \(next.name)", { appState.start(day: next, context: context) })
        case nil:
            return nil
        }
    }
}

// MARK: - Chips

/// Compact pills across the top, like Health's "Fitness 10,278 Steps".
private struct SummaryChips: View {
    @Environment(HealthService.self) private var health
    var summary: TrainingSummary

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if summary.plannedSessions > 0 {
                    Chip(title: "Week", value: "\(summary.doneSessions)/\(summary.plannedSessions)", tint: Theme.volt) {
                        ProgressRing(progress: Double(summary.doneSessions) / Double(summary.plannedSessions),
                                     tint: Theme.volt, lineWidth: 4)
                    }
                }
                ForEach(HealthMetric.summaryPills) { metric in
                    if let value = metric.latest(in: health.series) {
                        Chip(title: metric.chipTitle, value: metric.chipValue(value), tint: metric.tint) {
                            Image(systemName: metric.symbol).font(.system(size: 15, weight: .semibold))
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}

private struct Chip<Icon: View>: View {
    var title: String
    var value: String
    var tint: Color
    @ViewBuilder var icon: Icon

    var body: some View {
        HStack(spacing: 8) {
            icon
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(value).font(.footnote.weight(.semibold)).monospacedDigit()
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background(Theme.card, in: .rect(cornerRadius: Theme.pillRadius, style: .continuous))
    }
}

private extension HealthMetric {
    static let summaryPills: [HealthMetric] = [.steps, .activeEnergy, .restingHeartRate, .bodyMass]

    /// The most recent day's value. Keys are "yyyy-MM-dd", so the largest is the latest.
    func latest(in series: HealthSeries) -> Double? {
        series[self]?.max { $0.key < $1.key }?.value
    }

    var chipTitle: String {
        switch self {
        case .restingHeartRate: "Resting HR"
        case .heartRateVariability: "HRV"
        default: label
        }
    }

    func chipValue(_ value: Double) -> String {
        switch self {
        case .steps: format(value)
        default: "\(format(value)) \(unit)"
        }
    }
}
