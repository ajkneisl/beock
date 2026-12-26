import BeockKit
import Charts
import SwiftData
import SwiftUI

/// One finished session: its stats, a short review against the time before, heart rate from
/// Health, then sets grouped by exercise in plan order. Tap a set to fix a typo in place.
struct SessionDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthService.self) private var health
    @Bindable var session: WorkoutSession
    @State private var editingSet: SetLog?
    @State private var review: WorkoutReview?
    @State private var heart: HealthService.HeartSummary?

    private struct SetGroup: Identifiable {
        var id: String
        var slot: PlanSlot?
        var sets: [SetLog]
    }

    private var groups: [SetGroup] {
        Dictionary(grouping: session.sets) { $0.slot?.id }
            .map { key, sets in
                SetGroup(id: key?.uuidString ?? "unknown", slot: sets.first?.slot,
                         sets: sets.sorted { $0.setNumber < $1.setNumber })
            }
            .sorted {
                ($0.slot?.order ?? .max, $0.slot?.displayName ?? "") < ($1.slot?.order ?? .max, $1.slot?.displayName ?? "")
            }
    }

    private var volume: Double {
        session.sets.reduce(0) { $0 + $1.weight * Double($1.reps ?? 0) }
    }

    private var averageRest: Int? {
        let rests = session.sets.compactMap(\.restSeconds)
        return rests.isEmpty ? nil : rests.reduce(0, +) / rests.count
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                summaryCard
                if let review { reviewCard(review) }
                if let heart { heartCard(heart) }
                ForEach(groups) { group in
                    groupCard(group)
                }
                TextField("Notes", text: $session.notes, axis: .vertical)
                    .lineLimit(2...6)
                    .themeCard()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.canvas)
        .navigationTitle(session.day?.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: session.notes) { session.touch() }
        .onDisappear { try? context.save() }
        .sheet(item: $editingSet) { set in
            EditSetSheet(set: set)
                .presentationDetents([.height(320)])
        }
        // Recomputed after a set is edited.
        .task(id: session.sets.map { "\($0.id)\($0.weight)\($0.reps ?? -1)" }) { loadReview() }
        .task { await loadHeart() }
    }

    private func loadReview() {
        guard let snapshot = try? TrainingSnapshot(context: context),
              let info = snapshot.sessions.first(where: { $0.id == session.id }) else { return }
        review = WorkoutReview(session: info, snapshot: snapshot)
    }

    private func loadHeart() async {
        guard let end = session.endedAt else { return }
        heart = await health.heartRate(from: session.startedAt, to: end)
    }

    /// "Up on 3 of 4", one line per exercise, and the one suggestion.
    private func reviewCard(_ review: WorkoutReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(review.headline)
                .font(.title3.bold())
            ForEach(review.lines) { line in
                HStack(spacing: 8) {
                    Image(systemName: symbol(line.trend))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint(line.trend))
                        .frame(width: 16)
                    Text(line.exercise)
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(line.change)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint(line.trend))
                }
            }
            if let suggestion = review.suggestion {
                Divider().overlay(Color.white.opacity(0.08))
                Label(suggestion, systemImage: "lightbulb.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .labelStyle(SuggestionLabelStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }

    private func symbol(_ trend: WorkoutReview.Trend) -> String {
        switch trend {
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .same: "equal"
        case .new: "sparkle"
        }
    }

    private func tint(_ trend: WorkoutReview.Trend) -> Color {
        switch trend {
        case .up: Theme.accent
        case .down: Theme.caution
        case .same, .new: .secondary
        }
    }

    private func heartCard(_ heart: HealthService.HeartSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Heart Rate", systemImage: "heart.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
            HStack(alignment: .top) {
                TrainStat(label: "Average", value: "\(heart.average)", unit: "bpm")
                TrainStat(label: "Max", value: "\(heart.max)", unit: "bpm")
                TrainStat(label: "Min", value: "\(heart.min)", unit: "bpm")
            }
            if heart.points.count > 1 {
                Chart(heart.points, id: \.date) { point in
                    AreaMark(x: .value("Time", point.date), y: .value("BPM", point.bpm))
                        .foregroundStyle(.linearGradient(colors: [.red.opacity(0.35), .red.opacity(0.02)],
                                                         startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", point.date), y: .value("BPM", point.bpm))
                        .foregroundStyle(.red)
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: max(0, heart.min - 10)...(heart.max + 5))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) {
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .frame(height: 120)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themeCard()
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.startedAt.formatted(date: .abbreviated, time: PlanFormat.hasStartTime(session) ? .shortened : .omitted))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    TrainStat(label: "Duration",
                              value: session.endedAt.map { Int($0.timeIntervalSince(session.startedAt)).clockString } ?? "–")
                    TrainStat(label: "Sets", value: "\(session.sets.count)")
                }
                GridRow {
                    TrainStat(label: "Volume", value: volume.formatted(.number.precision(.fractionLength(0))), unit: "lb")
                    TrainStat(label: "Avg Rest", value: averageRest?.clockString ?? "–")
                }
            }
        }
        .themeCard()
    }

    private func groupCard(_ group: SetGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.slot?.displayName ?? "Exercise")
                .font(.headline)
            SetTableRow(set: "Set", weight: "Weight", reps: "Reps", rest: "Rest")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(group.sets) { set in
                Divider()
                Button { editingSet = set } label: {
                    SetTableRow(
                        set: "\(set.setNumber)",
                        weight: "\(set.weight.weightString) lb",
                        reps: set.reps.map(String.init) ?? "–",
                        rest: set.restSeconds?.clockString ?? ""
                    )
                    .font(.body.monospacedDigit())
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .themeCard()
    }
}

private struct SetTableRow: View {
    var set: String
    var weight: String
    var reps: String
    var rest: String

    var body: some View {
        HStack {
            Text(set).frame(width: 36, alignment: .leading).foregroundStyle(.secondary)
            Text(weight).frame(maxWidth: .infinity, alignment: .trailing)
            Text(reps).frame(width: 52, alignment: .trailing)
            Text(rest).frame(width: 56, alignment: .trailing).foregroundStyle(.secondary)
        }
    }
}

/// Icon in the accent color, text wrapping beside it.
private struct SuggestionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(Theme.accent)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}
