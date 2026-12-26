import Foundation
import Testing
@testable import BeockKit

struct AnalyticsTests {
    let calendar: Calendar = {
        var c = Calendar.beock
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        return f.date(from: s + "T12:00:00Z")!
    }

    func snapshot() -> (TrainingSnapshot, push: UUID, pull: UUID, legs: UUID) {
        let pushDay = DayInfo(id: UUID(), name: "Push", order: 1)
        let pullDay = DayInfo(id: UUID(), name: "Pull", order: 2)
        let legDay = DayInfo(id: UUID(), name: "Legs", order: 3)
        let press = SlotInfo(id: UUID(), dayID: pushDay.id, dayName: "Push", exerciseName: "Chest press", muscle: .chest, order: 1, sets: 3, repMin: 8, repMax: 10)
        let row = SlotInfo(id: UUID(), dayID: pullDay.id, dayName: "Pull", exerciseName: "Row", muscle: .back, order: 1, sets: 3, repMin: 8, repMax: 10)
        let face = SlotInfo(id: UUID(), dayID: pullDay.id, dayName: "Pull", exerciseName: "Face pull", muscle: .rearDelts, order: 2, sets: 3, repMin: 15, repMax: 15)
        let legPress = SlotInfo(id: UUID(), dayID: legDay.id, dayName: "Legs", exerciseName: "Leg press", muscle: .quads, order: 1, sets: 3, repMin: 8, repMax: 12)

        func session(_ day: DayInfo, _ when: String, _ slot: SlotInfo, _ weight: Double, _ reps: Int) -> SessionInfo {
            let d = date(when)
            return SessionInfo(id: UUID(), dayID: day.id, startedAt: d, sets: (1...3).map {
                SetInfo(slotID: slot.id, setNumber: $0, weight: weight, reps: reps, completedAt: d)
            })
        }
        // Weeks of Nov 2 .. Dec 14 2026 (Mondays). Push grows fast, pull slowly, legs once.
        let sessions = [
            session(pushDay, "2026-11-03", press, 150, 8),
            session(pullDay, "2026-11-04", row, 100, 8),
            session(legDay, "2026-11-05", legPress, 200, 10),
            session(pushDay, "2026-11-17", press, 170, 8),
            session(pullDay, "2026-11-18", row, 102, 8),
            session(pushDay, "2026-12-01", press, 190, 8),
            session(pullDay, "2026-12-02", row, 105, 8),
            session(pushDay, "2026-12-08", press, 205, 10),
            session(pullDay, "2026-12-09", row, 105, 10),
        ]
        return (TrainingSnapshot(days: [pushDay, pullDay, legDay], slots: [press, row, face, legPress], sessions: sessions), press.id, row.id, legDay.id)
    }

    @Test func adherenceMarksSkippedDays() {
        let (snap, _, _, legs) = snapshot()
        let weeks = Analytics.adherence(snap, weeks: 3, now: date("2026-12-15"), calendar: calendar)
        #expect(weeks.count == 3)
        #expect(weeks[1].entries.first { $0.dayID == legs }?.status == .skipped)
        // Current week: nothing scheduled, so upcoming.
        #expect(weeks[2].entries.allSatisfy { $0.status == .upcoming })
        #expect(weeks[1].doneCount == 2)
    }

    /// Push Mon, Pull Wed, Legs Fri, with sessions logged on the given days of the week of Dec 14.
    func thisWeek(now: String, done: [(day: String, on: String)] = []) -> WeekAdherence {
        let days = [("Push", 2), ("Pull", 4), ("Legs", 6)].enumerated().map { index, day in
            DayInfo(id: UUID(), name: day.0, order: index, weekday: day.1)
        }
        let sessions = done.map { item in
            SessionInfo(id: UUID(), dayID: days.first { $0.name == item.day }?.id, startedAt: date(item.on), sets: [])
        }
        let snap = TrainingSnapshot(days: days, slots: [], sessions: sessions)
        return Analytics.adherence(snap, weeks: 1, now: date(now), calendar: calendar)[0]
    }

    @Test func passedDayIsBehindUntilTheWeekEnds() {
        // Thursday, only Pull done: Push is behind, and there are 4 days for 2 workouts.
        let week = thisWeek(now: "2026-12-17", done: [("Pull", "2026-12-16")])
        #expect(week.entries.map(\.status) == [.behind, .done, .upcoming])
        #expect(week.skipped.isEmpty)
        #expect(week.daysLeft == 4)
        #expect(!week.isShortOnDays)

        // Still behind on Sunday, the last day.
        let sunday = thisWeek(now: "2026-12-20", done: [("Pull", "2026-12-16"), ("Legs", "2026-12-18")])
        #expect(sunday.behind.map(\.dayName) == ["Push"])
        #expect(sunday.daysLeft == 1)
        #expect(!sunday.isShortOnDays)
    }

    @Test func weekIsShortWhenWorkoutsOutnumberDays() {
        #expect(!thisWeek(now: "2026-12-18").isShortOnDays)
        let saturday = thisWeek(now: "2026-12-19")
        #expect(saturday.remaining.count == 3 && saturday.daysLeft == 2)
        #expect(saturday.isShortOnDays)

        // Training today uses the day up.
        let trained = thisWeek(now: "2026-12-20", done: [("Push", "2026-12-20"), ("Pull", "2026-12-16")])
        #expect(trained.remaining.count == 1 && trained.daysLeft == 0)
        #expect(trained.isShortOnDays)

        let complete = thisWeek(now: "2026-12-20", done: [("Push", "2026-12-14"), ("Pull", "2026-12-16"), ("Legs", "2026-12-20")])
        #expect(!complete.isShortOnDays)
        #expect(complete.next(on: date("2026-12-20"), calendar: calendar) == nil)
    }

    @Test func nextIsTodayThenBehindThenSoonest() {
        func next(_ now: String, _ done: [(day: String, on: String)] = []) -> String? {
            thisWeek(now: now, done: done).next(on: date(now), calendar: calendar)?.dayName
        }
        #expect(next("2026-12-16") == "Pull")
        #expect(next("2026-12-17") == "Push")
        #expect(next("2026-12-15", [("Push", "2026-12-14")]) == "Pull")
        // Legs was done early, so Friday goes to the one that's behind.
        #expect(next("2026-12-18", [("Push", "2026-12-14"), ("Legs", "2026-12-15")]) == "Pull")
    }

    @Test func adherenceStartsAtAccountWeek() {
        var (snap, _, _, legs) = snapshot()
        // Joined on Wed Dec 9: only that week and this one are scored, not the 6 before.
        snap.countingSince = date("2026-12-09")
        let weeks = Analytics.adherence(snap, weeks: 8, now: date("2026-12-15"), calendar: calendar)
        #expect(weeks.map(\.weekStart) == [date("2026-12-07"), date("2026-12-14")].map { calendar.weekStart(for: $0) })
        #expect(weeks[0].entries.first { $0.dayID == legs }?.status == .skipped)
        // No "skipped 2 of the last 4 weeks" from weeks before joining.
        #expect(!Analytics.nudges(snap, now: date("2026-12-15"), calendar: calendar).contains { $0.kind == .skippedDay })

        let sources = ReviewSources(snapshot: snap, health: [:], compact: false, now: date("2026-12-15"), calendar: calendar)
        #expect(sources.lines == ["2 workouts over 2 weeks"])

        let prompt = ReviewPrompt.userMessage(snapshot: snap, health: [:], now: date("2026-12-15"), calendar: calendar)
        #expect(prompt.contains("earlier weeks are not scored"))
    }

    @Test func pushOutpacesPull() {
        let (snap, _, _, _) = snapshot()
        let trend = Analytics.categoryTrend(snap, weeks: 8, now: date("2026-12-15"), calendar: calendar)
        let last = trend.filter { $0.weekStart == trend.map(\.weekStart).max() }
        let push = last.first { $0.category == .push }!.percentChange
        let pull = last.first { $0.category == .pull }!.percentChange
        #expect(push > pull + 10)

        let nudges = Analytics.nudges(snap, now: date("2026-12-15"), calendar: calendar)
        #expect(nudges.contains { $0.kind == .imbalance })
        #expect(nudges.contains { $0.kind == .skippedDay && $0.title.hasPrefix("Legs") })
        #expect(nudges.contains { $0.kind == .staleSlot && $0.title.hasPrefix("Face pull") })
        #expect(nudges.contains { $0.kind == .progressionReady })
    }

    @Test func progressionReadyUsesLastSession() {
        let (snap, press, row, _) = snapshot()
        let ready = Set(Analytics.progressionReady(snap).map(\.id))
        #expect(ready == [press, row])
    }

    @Test func promptMentionsKeyFacts() {
        let (snap, _, _, _) = snapshot()
        let text = ReviewPrompt.userMessage(snapshot: snap, health: [.restingHeartRate: ["2026-12-14": 58]], now: date("2026-12-15"), calendar: calendar)
        #expect(text.contains("Legs=skipped"))
        #expect(text.contains("(this week, 6 days left): Push=upcoming"))
        #expect(text.contains("Ready to increase weight"))
        #expect(text.contains("Resting Heart Rate"))
    }
}
