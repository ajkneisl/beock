import BeockKit
import SwiftData
import SwiftUI

/// One training day: its name, its place in the week and calendar, and its exercises in order, with
/// swap (archive + replace) and reorder.
struct DayDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(PhoneWatchBridge.self) private var watch
    @Environment(CalendarService.self) private var calendar

    var day: PlanDay
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt == nil }, sort: \WorkoutSession.startedAt, order: .reverse)
    private var activeSessions: [WorkoutSession]

    @State private var editorTarget: SlotEditorTarget?
    @State private var name: String
    @FocusState private var isEditingName: Bool

    init(day: PlanDay) {
        self.day = day
        _name = State(initialValue: day.name)
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TrainStat(label: "Exercises", value: "\(day.activeSlots.count)")
                        TrainStat(label: "Sets", value: "\(day.activeSlots.reduce(0) { $0 + $1.sets })")
                        TrainStat(label: "Time", value: "\(PlanFormat.minutes(day))", unit: "min")
                    }
                    if let lastDone {
                        Text("Last done \(lastDone.formatted(.relative(presentation: .named)))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 12, trailing: 4))

                Button(action: start) {
                    Label(activeSessions.isEmpty ? "Start" : "Resume", systemImage: "play.fill")
                }
                .buttonStyle(AccentButtonStyle())
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section("Name") {
                TextField("Name", text: $name)
                    .focused($isEditingName)
                    .submitLabel(.done)
                    .onSubmit(rename)
                    .onChange(of: isEditingName) { if !isEditingName { rename() } }
                    .onChange(of: day.name) { name = day.name }
            }
            .listRowBackground(Theme.card)

            DayCalendarSection(day: day)
                .listRowBackground(Theme.card)

            Section {
                ForEach(day.activeSlots) { slot in
                    Button { editorTarget = .edit(slot) } label: {
                        SlotRow(slot: slot)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(slot.logs.isEmpty ? "Delete" : "Archive", systemImage: slot.logs.isEmpty ? "trash" : "archivebox",
                               role: slot.logs.isEmpty ? .destructive : nil) {
                            remove(slot)
                        }
                        .tint(slot.logs.isEmpty ? .red : .gray)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Swap", systemImage: "arrow.triangle.2.circlepath") { swap(slot) }
                            .tint(Theme.accent)
                    }
                    .contextMenu {
                        Button("Swap", systemImage: "arrow.triangle.2.circlepath") { swap(slot) }
                        Button(slot.logs.isEmpty ? "Delete" : "Archive", systemImage: slot.logs.isEmpty ? "trash" : "archivebox",
                               role: slot.logs.isEmpty ? .destructive : nil) {
                            remove(slot)
                        }
                    }
                }
                .onMove(perform: move)

                Button("Add Exercise", systemImage: "plus") {
                    editorTarget = .new(SlotTemplate(order: nextOrder))
                }
                .foregroundStyle(Theme.accent)
            } header: {
                Text("Exercises")
            }
            .listRowBackground(Theme.card)

            if !day.archivedSlots.isEmpty {
                Section("Archived") {
                    ForEach(day.archivedSlots) { slot in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.displayName)
                                Text("\(slot.targetLabel) · \(slot.logs.count) sets")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore") { unarchive(slot) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationTitle(day.name)
        // Going back with the keyboard still up keeps the new name too.
        .onDisappear(perform: rename)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(item: $editorTarget) { target in
            switch target {
            case let .edit(slot):
                SlotEditorView(day: day, slot: slot)
            case let .new(template):
                SlotEditorView(day: day, template: template)
            }
        }
    }

    /// When this day was last trained.
    private var lastDone: Date? {
        day.slots.flatMap(\.logs).compactMap { $0.session?.startedAt }.max()
    }

    private var nextOrder: Int {
        (day.slots.map(\.order).max() ?? 0) + 1
    }

    // MARK: Actions

    private func start() {
        if let active = activeSessions.first {
            appState.activeSession = active
        } else {
            appState.start(day: day, context: context)
        }
    }

    private func rename() {
        // The day can be deleted by a sync while this page is open.
        guard day.modelContext != nil else { return }
        if day.rename(to: name) {
            calendar.updateTitle(for: day)
            save()
        }
        name = day.name
    }

    private func save() {
        try? context.save()
        watch.sendPlan(context: context)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ordered = day.activeSlots
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, slot) in ordered.enumerated() where slot.order != index + 1 {
            slot.order = index + 1
            slot.touch()
        }
        save()
    }

    /// Archive the slot (history stays on it) and open the editor for its replacement.
    private func swap(_ slot: PlanSlot) {
        slot.archived = true
        slot.touch()
        save()
        editorTarget = .new(SlotTemplate(
            order: slot.order, sets: slot.sets, repMin: slot.repMin, repMax: slot.repMax,
            restSeconds: slot.restSeconds, supersetGroup: slot.supersetGroup
        ))
    }

    /// Delete a never-logged slot; archive one with history.
    private func remove(_ slot: PlanSlot) {
        if slot.logs.isEmpty {
            context.deleteSynced(slot)
        } else {
            slot.archived = true
            slot.touch()
        }
        save()
    }

    private func unarchive(_ slot: PlanSlot) {
        slot.archived = false
        slot.order = (day.activeSlots.map(\.order).max() ?? 0) + 1
        slot.touch()
        save()
    }
}

/// One exercise with its precise numbers: target, rest, working weight, last session's sets, and
/// the next weight once it's ready to go up.
private struct SlotRow: View {
    var slot: PlanSlot

    var body: some View {
        let advice = slot.advice()
        HStack(alignment: .top, spacing: 10) {
            if let group = slot.supersetGroup {
                Text(group)
                    .font(.caption.weight(.bold))
                    .frame(width: 22, height: 22)
                    .background(Theme.violet.opacity(0.2), in: Theme.tagShape)
                    .foregroundStyle(Theme.violet)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(slot.displayName).font(.headline)
                Text("\(slot.targetLabel) · rest \(slot.restSeconds.clockString)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let last = lastSession {
                    Text("Last: " + last.sets.map { "\($0.weight.weightString)×\($0.reps.map(String.init) ?? "?")" }
                        .joined(separator: " ") + " · " + last.date.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                if case let .increase(from, to) = advice.kind {
                    HStack(spacing: 3) {
                        ReadyArrow()
                        Text("Go up: \(from.weightString) → \(to.weightString) lb")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                }
            }
            Spacer()
            if let weight = slot.currentWeight {
                ValueUnit(value: weight.weightString, unit: slot.exercise?.perSide == true ? "lb/side" : "lb",
                          size: 22, tint: .primary)
            }
        }
        .contentShape(.rect)
    }

    /// The sets from the latest session that logged this exercise.
    private var lastSession: (date: Date, sets: [SetLog])? {
        guard let session = slot.logs.max(by: { $0.completedAt < $1.completedAt })?.session else { return nil }
        return (session.startedAt, session.sets(for: slot))
    }
}
