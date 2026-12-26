import BeockKit
import Charts
import SwiftData
import SwiftUI

/// Progress for one slot (an exercise on a specific day): est. 1RM line, top weights, sessions.
struct SlotHistoryView: View {
    @Environment(\.modelContext) private var context
    var slot: PlanSlot
    @State private var range: Range = .sixMonths

    enum Range: String, CaseIterable, Identifiable {
        case threeMonths = "3M", sixMonths = "6M", all = "All"
        var id: String { rawValue }

        var cutoff: Date {
            let calendar = Calendar.beock
            switch self {
            case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: .now) ?? .distantPast
            case .sixMonths: return calendar.date(byAdding: .month, value: -6, to: .now) ?? .distantPast
            case .all: return .distantPast
            }
        }
    }

    private struct LogGroup: Identifiable {
        var session: WorkoutSession
        var sets: [SetLog]
        var id: UUID { session.id }
    }

    private var allPoints: [SlotPoint] {
        // Reading `slot.logs` keeps the view observing new and edited sets.
        _ = slot.logs.count
        guard let snapshot = try? TrainingSnapshot(context: context) else { return [] }
        return Analytics.series(snapshot, slotID: slot.id)
    }

    private var groups: [LogGroup] {
        let withSession = slot.logs.filter { $0.session != nil }
        return Dictionary(grouping: withSession) { $0.session!.id }
            .compactMap { _, sets in
                sets.first?.session.map { LogGroup(session: $0, sets: sets.sorted { $0.setNumber < $1.setNumber }) }
            }
            .sorted { $0.session.startedAt > $1.session.startedAt }
    }

    /// Short status pill: "205 → 210 lb" when ready, "Hold" otherwise.
    private var status: (String, String, Color)? {
        switch slot.advice().kind {
        case let .increase(from, to):
            ("arrow.up", "\(from.weightString) → \(to.weightString) lb", Theme.accent)
        case .hold:
            ("equal", "Hold", Theme.timer)
        case .repsUnknown, .firstTime:
            nil
        }
    }

    var body: some View {
        let points = allPoints
        let visible = points.filter { $0.date >= range.cutoff }
        ScrollView {
            VStack(spacing: 12) {
                Picker("Range", selection: $range) {
                    ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                chartCard(visible)
                statsCard(points)
                sessionsCard

                if !slot.notes.isEmpty {
                    Text(slot.notes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .themeCard()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.canvas)
        .navigationTitle(slot.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chartCard(_ visible: [SlotPoint]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                legend("Est. 1RM", Theme.accent)
                legend("Top weight", .secondary)
                Spacer()
            }
            if visible.isEmpty {
                Text("No data")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart {
                    ForEach(visible) { point in
                        if let e1rm = point.bestE1RM {
                            LineMark(x: .value("Date", point.date), y: .value("lb", e1rm))
                                .foregroundStyle(Theme.accent)
                                .interpolationMethod(.monotone)
                        }
                        PointMark(x: .value("Date", point.date), y: .value("lb", point.topWeight))
                            .foregroundStyle(Color.secondary)
                            .symbolSize(24)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 200)
            }
        }
        .themeCard()
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func statsCard(_ points: [SlotPoint]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    TrainStat(label: "Weight", value: slot.currentWeight?.weightString ?? "–", unit: "lb", tint: Theme.accent)
                    TrainStat(label: "Best Est. 1RM",
                              value: points.compactMap(\.bestE1RM).max().map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–",
                              unit: "lb")
                }
                GridRow {
                    TrainStat(label: "Target", value: slot.targetLabel)
                    TrainStat(label: "Sessions", value: "\(points.count)")
                }
            }
            if let status {
                Label(status.1, systemImage: status.0)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(status.2.opacity(0.18), in: Theme.smallShape)
            }
        }
        .themeCard()
    }

    private var sessionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sessions").font(.headline)
            if groups.isEmpty {
                Text("None yet").foregroundStyle(.secondary)
            }
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                if index > 0 { Divider() }
                HStack(alignment: .firstTextBaseline) {
                    Text(group.session.startedAt.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits)))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(group.sets.map { "\($0.weight.weightString)×\($0.reps.map(String.init) ?? "–")" }.joined(separator: "  "))
                        .font(.subheadline.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .themeCard()
    }
}
