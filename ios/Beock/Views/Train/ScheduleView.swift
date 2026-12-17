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

    /// "Mon 6:00 PM", or nil when unscheduled.
    static func short(weekday: Int?, minuteOfDay: Int?) -> String? {
        guard let weekday, (1...7).contains(weekday) else { return nil }
        let calendar = Calendar.current
        let name = calendar.shortWeekdaySymbols[weekday - 1]
        guard let minute = minuteOfDay,
              let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now)
        else { return name }
        return "\(name) \(date.formatted(date: .omitted, time: .shortened))"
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
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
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
            get: { drafts[day.id] ?? ScheduleDraft(weekday: day.weekday, time: Self.time(for: day.minuteOfDay)) },
            set: { drafts[day.id] = $0 }
        )
    }

    private func load() {
        for day in days where drafts[day.id] == nil {
            drafts[day.id] = ScheduleDraft(weekday: day.weekday, time: Self.time(for: day.minuteOfDay))
        }
    }

    private func save() {
        let cal = Calendar.current
        for day in days {
            guard let draft = drafts[day.id] else { continue }
            let parts = cal.dateComponents([.hour, .minute], from: draft.time)
            let minute = draft.weekday == nil ? nil : (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            if day.weekday != draft.weekday || day.minuteOfDay != minute {
                day.weekday = draft.weekday
                day.minuteOfDay = minute
                day.touch()
            }
        }
        if calendar.hasAccess, updateCalendar {
            calendar.apply(days: days)
        }
        try? context.save()
        watch.sendPlan(context: context)
        dismiss()
    }

    /// Default to 6:00 PM for days without a time.
    private static func time(for minuteOfDay: Int?) -> Date {
        let minute = minuteOfDay ?? 18 * 60
        return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
    }
}

private struct ScheduleDraft {
    var weekday: Int?
    var time: Date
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
