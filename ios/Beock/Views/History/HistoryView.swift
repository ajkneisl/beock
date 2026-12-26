import BeockKit
import SwiftData
import SwiftUI

/// Past sessions by week, and per-slot history (archived slots included).
struct HistoryView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case sessions = "Sessions", exercises = "Exercises"
        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(PhoneWatchBridge.self) private var watch
    @State private var mode: Mode = .sessions

    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt != nil }, sort: \WorkoutSession.startedAt, order: .reverse)
    private var sessions: [WorkoutSession]
    @Query(sort: \PlanDay.order) private var days: [PlanDay]

    private struct WeekGroup: Identifiable {
        var start: Date
        var sessions: [WorkoutSession]
        var id: Date { start }
    }

    private var weeks: [WeekGroup] {
        let calendar = Calendar.beock
        let grouped = Dictionary(grouping: sessions) { calendar.weekStart(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { WeekGroup(start: $0, sessions: grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .sessions: sessionsContent
                case .exercises: exercisesContent
                }
            }
            .background(Theme.canvas)
            .navigationTitle("History")
            .navigationDestination(for: WorkoutSession.self) { SessionDetailView(session: $0) }
            .navigationDestination(for: PlanSlot.self) { SlotHistoryView(slot: $0) }
        }
    }

    private var modePicker: some View {
        Picker("View", selection: $mode) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private var sessionsContent: some View {
        List {
            modePicker
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))

            if sessions.isEmpty {
                ContentUnavailableView("No Workouts", systemImage: "dumbbell")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(weeks) { week in
                    Section {
                        ForEach(week.sessions) { session in
                            ZStack {
                                NavigationLink(value: session) { EmptyView() }
                                    .opacity(0)
                                SessionCard(session: session)
                            }
                            .cardRow()
                            .swipeActions {
                                Button(role: .destructive) {
                                    delete(session)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text(weekTitle(week.start))
                            Spacer()
                            Text("\(week.sessions.count) workout\(week.sessions.count == 1 ? "" : "s")")
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .textCase(nil)
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var exercisesContent: some View {
        ScrollView {
            VStack(spacing: 10) {
                modePicker
                    .padding(.bottom, 4)
                if days.isEmpty {
                    ContentUnavailableView("No Plan", systemImage: "list.bullet.rectangle")
                        .padding(.top, 40)
                } else {
                    ForEach(days) { day in
                        let slots = day.activeSlots + day.archivedSlots
                        if !slots.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                TrainCardLabel(title: day.name, chevron: false)
                                    .padding(.bottom, 4)
                                ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                                    if index > 0 { Divider() }
                                    NavigationLink(value: slot) {
                                        SlotRow(slot: slot, archived: slot.archived)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .themeCard()
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    /// Deleting an open workout ends it on the watch too (as discarded: nothing goes to Health).
    private func delete(_ session: WorkoutSession) {
        if session.isActive {
            if var gone = WatchLiveSession(session: session) {
                gone.discarded = true
                watch.sendClosure(gone)
            }
            LiveActivityController.end(sessionID: session.id)
            if appState.activeSession?.id == session.id { appState.activeSession = nil }
        }
        context.deleteSynced(session)
        try? context.save()
    }

    private func weekTitle(_ start: Date) -> String {
        let calendar = Calendar.beock
        if start == calendar.weekStart(for: .now) { return "This Week" }
        return "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

private struct SessionCard: View {
    var session: WorkoutSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TrainCardLabel(title: session.day?.name ?? "Workout")
                    .layoutPriority(1)
                Spacer()
                Text(PlanFormat.when(session))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            HStack {
                TrainStat(label: "Time", value: PlanFormat.minutes(session).map(String.init) ?? "–", unit: "min", size: 22)
                TrainStat(label: "Sets", value: "\(session.sets.count)", size: 22)
                TrainStat(label: "Volume", value: PlanFormat.compact(PlanFormat.volume(session)), unit: "lb", size: 22)
            }
        }
        .contentShape(.rect)
    }
}

private struct SlotRow: View {
    var slot: PlanSlot
    var archived: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(slot.displayName)
                        .foregroundStyle(archived ? .secondary : .primary)
                    if archived {
                        Image(systemName: "archivebox")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Archived")
                    }
                }
                Text(slot.targetLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let weight = slot.currentWeight {
                ValueUnit(value: weight.weightString, unit: "lb", size: 18, tint: .primary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}
