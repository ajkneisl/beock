import BeockKit
import EventKit
import Foundation

/// Mirrors the weekly schedule (PlanDay.weekday + minuteOfDay) into recurring Apple Calendar events.
/// Each event links back with beock://start?day=<id>.
@Observable
final class CalendarService {
    private let store = EKEventStore()
    private(set) var hasAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    var lastError: String?
    static let workoutMinutes = 60

    func requestAccess() async {
        do {
            hasAccess = try await store.requestFullAccessToEvents()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Create, move or remove each day's recurring event to match the plan.
    func apply(days: [PlanDay]) {
        guard hasAccess else { return }
        for day in days {
            let existing = day.calendarEventID.flatMap { store.event(withIdentifier: $0) }
            guard let weekday = day.weekday, let minute = day.minuteOfDay else {
                if let existing { try? store.remove(existing, span: .futureEvents, commit: false) }
                day.calendarEventID = nil
                continue
            }
            guard let start = Self.nextOccurrence(weekday: weekday, minuteOfDay: minute) else { continue }

            let event = existing ?? EKEvent(eventStore: store)
            if existing == nil { event.calendar = store.defaultCalendarForNewEvents }
            event.title = Self.title(for: day)
            event.startDate = start
            event.endDate = start.addingTimeInterval(TimeInterval(Self.workoutMinutes * 60))
            event.url = URL(string: "beock://start?day=\(day.id.uuidString)")
            event.notes = day.activeSlots.map { "• \($0.displayName) \($0.targetLabel)" }.joined(separator: "\n")
            event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)]
            event.alarms = [EKAlarm(relativeOffset: -30 * 60)]
            do {
                try store.save(event, span: .futureEvents, commit: false)
                day.calendarEventID = event.eventIdentifier
            } catch {
                lastError = error.localizedDescription
            }
        }
        do { try store.commit() } catch { lastError = error.localizedDescription }
    }

    /// Whether the day's event is still in the calendar (it may have been deleted there).
    func hasEvent(for day: PlanDay) -> Bool {
        event(for: day) != nil
    }

    /// Put a renamed day's new name on its event, leaving the rest of the event alone.
    func updateTitle(for day: PlanDay) {
        guard let event = event(for: day) else { return }
        event.title = Self.title(for: day)
        do {
            try store.save(event, span: .futureEvents, commit: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func event(for day: PlanDay) -> EKEvent? {
        guard hasAccess, let id = day.calendarEventID else { return nil }
        return store.event(withIdentifier: id)
    }

    private static func title(for day: PlanDay) -> String {
        "\(day.name) workout"
    }

    /// Remove a day's recurring event (call before deleting the day).
    func removeEvent(for day: PlanDay) {
        guard let event = event(for: day) else { return }
        do {
            try store.remove(event, span: .futureEvents, commit: true)
        } catch {
            lastError = error.localizedDescription
        }
        day.calendarEventID = nil
    }

    static func nextOccurrence(weekday: Int, minuteOfDay: Int, from now: Date = .now, calendar: Calendar = .current) -> Date? {
        var components = DateComponents()
        components.weekday = weekday
        components.hour = minuteOfDay / 60
        components.minute = minuteOfDay % 60
        return calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime)
    }
}
