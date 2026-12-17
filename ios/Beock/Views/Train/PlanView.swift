import BeockKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The plan: one compact card per day. Tap a day for its exercises and details; tap play to start.
struct PlanView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(PhoneWatchBridge.self) private var watch
    @Environment(CalendarService.self) private var calendar

    @Query(sort: \PlanDay.order) private var days: [PlanDay]
    @Query(filter: #Predicate<WorkoutSession> { $0.endedAt == nil }, sort: \WorkoutSession.startedAt, order: .reverse)
    private var activeSessions: [WorkoutSession]

    @State private var showSchedule = false
    @State private var showAddDay = false
    @State private var newDayName = ""
    @State private var blockedDeletion: PlanDay?
    @State private var showFileImporter = false
    @State private var importMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if days.isEmpty {
                    emptyState
                } else {
                    dayList
                }
            }
            .navigationTitle("Train")
            .navigationDestination(for: PlanDay.self) { DayDetailView(day: $0) }
            .toolbar {
                if !days.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Schedule", systemImage: "calendar.badge.clock") { showSchedule = true }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Day", systemImage: "plus") {
                        newDayName = ""
                        showAddDay = true
                    }
                }
            }
            .sheet(isPresented: $showSchedule) { ScheduleView() }
            .alert("New Day", isPresented: $showAddDay) {
                TextField("Name", text: $newDayName)
                Button("Cancel", role: .cancel) {}
                Button("Add") { addDay() }
            }
            .alert(
                "Can't delete \(blockedDeletion?.name ?? "day")",
                isPresented: Binding(get: { blockedDeletion != nil }, set: { if !$0 { blockedDeletion = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("It has logged sets. Archive its exercises instead.")
            }
            .alert(
                "Import",
                isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText, .plainText]
            ) { result in
                switch result {
                case let .success(url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    importNote(try? String(contentsOf: url, encoding: .utf8))
                case let .failure(error):
                    importMessage = error.localizedDescription
                }
            }
        }
    }

    private var dayList: some View {
        List {
            if let active = activeSessions.first {
                Button {
                    appState.activeSession = active
                } label: {
                    Label("Resume \(active.day?.name ?? "Workout")", systemImage: "play.fill")
                }
                .buttonStyle(VoltCapsuleStyle())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            }

            ForEach(days) { day in
                ZStack {
                    NavigationLink(value: day) { EmptyView() }
                        .opacity(0)
                    DayCard(day: day, canStart: activeSessions.isEmpty) { start(day) }
                }
                .cardRow()
                .swipeActions(edge: .leading) {
                    Button("Start", systemImage: "play.fill") { start(day) }
                        .tint(Theme.volt)
                }
            }
            .onMove(perform: moveDays)
            .onDelete(perform: deleteDays)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.black)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Plan", systemImage: "dumbbell")
        } description: {
            Text("Add a day or import a Gym.md file.")
        } actions: {
            Button("Add a Day") {
                newDayName = ""
                showAddDay = true
            }
            .buttonStyle(VoltCapsuleStyle(compact: true))
            Button("Import File") { showFileImporter = true }
        }
    }

    // MARK: Actions

    private func start(_ day: PlanDay) {
        if let active = activeSessions.first {
            appState.activeSession = active
        } else {
            appState.start(day: day, context: context)
        }
    }

    private func addDay() {
        let name = newDayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let day = PlanDay(name: name, order: (days.map(\.order).max() ?? 0) + 1)
        context.insert(day)
        try? context.save()
        watch.sendPlan(context: context)
    }

    private func moveDays(from source: IndexSet, to destination: Int) {
        var ordered = days
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, day) in ordered.enumerated() where day.order != index + 1 {
            day.order = index + 1
            day.touch()
        }
        try? context.save()
        watch.sendPlan(context: context)
    }

    private func deleteDays(at offsets: IndexSet) {
        for index in offsets {
            let day = days[index]
            if day.slots.contains(where: { !$0.logs.isEmpty }) {
                blockedDeletion = day
                continue
            }
            calendar.removeEvent(for: day)
            context.deleteSynced(day)
        }
        try? context.save()
        watch.sendPlan(context: context)
    }

    private func importNote(_ text: String?) {
        guard let text else {
            importMessage = "Couldn't read the note."
            return
        }
        do {
            let summary = try GymNoteImporter.importPlan(GymNoteImporter.parse(text), into: context)
            watch.sendPlan(context: context)
            importMessage = "\(summary.days) days, \(summary.slots) exercises, \(summary.sessions) sessions."
        } catch {
            importMessage = "Import failed: \(error.localizedDescription)"
        }
    }
}

/// One line per day: the essentials only. The exercises and their details are on the day's page.
private struct DayCard: View {
    var day: PlanDay
    var canStart: Bool
    var onStart: () -> Void

    var body: some View {
        let slots = day.activeSlots
        let ready = slots.filter(PlanFormat.isReady).count
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(day.name)
                    .font(.title3.bold())
                    .lineLimit(1)
                Text(summary(slots))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if ready > 0 {
                    HStack(spacing: 3) {
                        ReadyArrow()
                        Text("\(ready) ready to go up")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.volt)
                }
            }
            Spacer(minLength: 8)
            Button(action: onStart) {
                Image(systemName: "play.fill")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Theme.volt, in: .circle)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(canStart ? "Start \(day.name)" : "Resume")
        }
        .contentShape(.rect)
    }

    private func summary(_ slots: [PlanSlot]) -> String {
        var parts = ["\(slots.count) exercise\(slots.count == 1 ? "" : "s")"]
        let minutes = PlanFormat.minutes(day)
        if minutes > 0 { parts.append("~\(minutes) min") }
        if let schedule = ScheduleFormat.short(weekday: day.weekday, minuteOfDay: day.minuteOfDay) {
            parts.append(schedule)
        }
        return parts.joined(separator: " · ")
    }
}
