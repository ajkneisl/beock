import BeockKit
import SwiftData
import SwiftUI

enum ScheduleFormat {
    /// "Monday · 6:00 PM", or nil when unscheduled.
    static func label(weekday: Int?, minuteOfDay: Int?) -> String? {
        guard let weekday, (1...7).contains(weekday) else { return nil }
        let calendar = Calendar.current
        let name = calendar.weekdaySymbols[weekday - 1]
        guard let minute = minuteOfDay,
              let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now)
        else { return name }
        return "\(name) · \(date.formatted(date: .omitted, time: .shortened))"
    }

    /// "Mon", or nil when unscheduled.
    static func short(weekday: Int?) -> String? {
        guard let weekday, (1...7).contains(weekday) else { return nil }
        return Calendar.current.shortWeekdaySymbols[weekday - 1]
    }
}

/// Assign each plan day a weekday and time, and mirror the week into Apple Calendar.
struct ScheduleView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarService.self) private var calendar
    @Environment(PhoneWatchBridge.self) private var watch

    @Query(sort: \PlanDay.order) private var days: [PlanDay]

    @State private var drafts: [UUID: ScheduleDraft] = [:]
    @State private var updateCalendar = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Week") {
                    ForEach(days) { day in
                        DayScheduleRow(name: day.name, draft: binding(for: day))
                    }
                }
                .listRowBackground(Theme.card)

                Section {
                    if calendar.hasAccess {
                        Toggle("Apple Calendar", isOn: $updateCalendar)
                    } else {
                        Button("Connect Calendar", systemImage: "calendar.badge.plus") {
                            Task { await calendar.requestAccess() }
                        }
                    }
                    if let error = calendar.lastError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle("Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .onAppear(perform: load)
        }
    }

    private func binding(for day: PlanDay) -> Binding<ScheduleDraft> {
        Binding(
            get: { drafts[day.id] ?? ScheduleDraft(day) },
            set: { drafts[day.id] = $0 }
        )
    }

    private func load() {
        for day in days where drafts[day.id] == nil {
            drafts[day.id] = ScheduleDraft(day)
        }
    }

    private func save() {
        for day in days {
            drafts[day.id]?.apply(to: day)
        }
        if calendar.hasAccess, updateCalendar {
            calendar.apply(days: days)
        }
        try? context.save()
        watch.sendPlan(context: context)
        dismiss()
    }
}

/// One day's weekday, time and Apple Calendar event, for the day's own page. Changes save right away.
struct DayCalendarSection: View {
    @Environment(\.modelContext) private var context
    @Environment(CalendarService.self) private var calendar
    @Environment(PhoneWatchBridge.self) private var watch

    var day: PlanDay

    var body: some View {
        Section("Calendar") {
            DayScheduleRow(name: "Day", draft: schedule)
            if !calendar.hasAccess {
                Button("Connect Calendar", systemImage: "calendar.badge.plus") {
                    Task {
                        await calendar.requestAccess()
                        if calendar.hasAccess, day.weekday != nil { addEvent() }
                    }
                }
                .foregroundStyle(Theme.accent)
            } else if day.weekday != nil {
                Toggle("Apple Calendar", isOn: inCalendar)
                    .tint(Theme.accent)
            }
            if let error = calendar.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var schedule: Binding<ScheduleDraft> {
        Binding(
            get: { ScheduleDraft(day) },
            set: { draft in
                // A newly scheduled day goes in the calendar. One that was taken out stays out.
                let isNew = day.weekday == nil
                guard draft.apply(to: day) else { return }
                if isNew || calendar.hasEvent(for: day) { calendar.apply(days: [day]) }
                save()
            }
        )
    }

    private var inCalendar: Binding<Bool> {
        Binding(
            get: { calendar.hasEvent(for: day) },
            set: { isOn in
                if isOn {
                    addEvent()
                } else {
                    calendar.removeEvent(for: day)
                    save()
                }
            }
        )
    }

    private func addEvent() {
        // The event needs a time: keep the one on screen if the day has none yet.
        ScheduleDraft(day).apply(to: day)
        calendar.apply(days: [day])
        save()
    }

    private func save() {
        try? context.save()
        watch.sendPlan(context: context)
    }
}

private struct ScheduleDraft {
    var weekday: Int?
    /// 6:00 PM for days without a time.
    var time: Date

    init(_ day: PlanDay) {
        let minute = day.minuteOfDay ?? 18 * 60
        weekday = day.weekday
        time = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
    }

    /// Puts the draft on the day. False when nothing changed.
    @discardableResult
    func apply(to day: PlanDay) -> Bool {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let minute = weekday == nil ? nil : (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard day.weekday != weekday || day.minuteOfDay != minute else { return false }
        day.weekday = weekday
        day.minuteOfDay = minute
        day.touch()
        return true
    }
}

private struct DayScheduleRow: View {
    var name: String
    @Binding var draft: ScheduleDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(name, selection: $draft.weekday) {
                Text("Off").tag(Int?.none)
                ForEach(1...7, id: \.self) { weekday in
                    Text(Calendar.current.weekdaySymbols[weekday - 1]).tag(Optional(weekday))
                }
            }
            .font(.headline)
            if draft.weekday != nil {
                DatePicker("Time", selection: $draft.time, displayedComponents: .hourAndMinute)
            }
        }
    }
}
