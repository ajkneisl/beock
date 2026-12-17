import Foundation
import SwiftData

/// Parses the Obsidian `Gym.md` note (5-day split tables + weight history) into plain values,
/// then writes them into SwiftData.
public struct ImportedPlan: Sendable, Equatable {
    public struct Slot: Sendable, Equatable {
        public var order: Int
        public var exerciseName: String
        public var sets: Int
        public var repMin: Int
        public var repMax: Int
        public var perSide: Bool
        public var weight: Double?
        public var notes: String
        public var restSeconds: Int?
        public var supersetWith: Int?
    }

    public struct Day: Sendable, Equatable {
        public var order: Int
        public var name: String
        public var slots: [Slot]
    }

    public struct HistoryEntry: Sendable, Equatable {
        public var date: Date
        public var dayOrder: Int
        public var exerciseName: String
        public var weight: Double
        public var sets: Int?
        public var reps: Int?
    }

    public var days: [Day]
    public var history: [HistoryEntry]
}

public enum GymNoteImporter {
    // MARK: Parsing

    public static func parse(_ markdown: String) -> ImportedPlan {
        var days: [ImportedPlan.Day] = []
        var history: [ImportedPlan.HistoryEntry] = []
        var section: Section = .none

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                let title = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if let match = title.firstMatch(of: /^Day\s+(\d+)\s*:\s*(.+)$/) {
                    days.append(.init(order: Int(match.1) ?? days.count + 1, name: String(match.2), slots: []))
                    section = .day
                } else if title.lowercased().contains("history") {
                    section = .history
                } else {
                    section = .none
                }
                continue
            }
            guard line.hasPrefix("|") else { continue }
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                .dropFirst().dropLast()
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard !cells.isEmpty, !isHeaderOrRule(cells) else { continue }

            switch section {
            case .day:
                if let slot = parseSlot(cells), !days.isEmpty { days[days.count - 1].slots.append(slot) }
            case .history:
                if let entry = parseHistory(cells) { history.append(entry) }
            case .none:
                break
            }
        }
        return ImportedPlan(days: days, history: history)
    }

    private enum Section { case none, day, history }

    private static func isHeaderOrRule(_ cells: [String]) -> Bool {
        if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { return true }
        let first = cells[0].lowercased()
        return first == "exercise" || first == "date"
    }

    static func parseSlot(_ cells: [String]) -> ImportedPlan.Slot? {
        guard cells.count >= 2 else { return nil }
        let nameCell = cells[0]
        let order: Int
        let name: String
        if let match = nameCell.firstMatch(of: /^(\d+)\s+(.+)$/) {
            order = Int(match.1) ?? 0
            name = String(match.2)
        } else {
            order = 0
            name = nameCell
        }
        guard let scheme = parseScheme(cells[1]) else { return nil }
        let weightCell = cells.count > 2 ? cells[2] : ""
        let notes = cells.count > 3 ? cells[3] : ""
        let perSide = scheme.perSide || weightCell.contains("/side") || weightCell.contains("/leg")
            || name.lowercased().contains("single-arm")

        return .init(
            order: order, exerciseName: name, sets: scheme.sets, repMin: scheme.repMin, repMax: scheme.repMax,
            perSide: perSide, weight: parseWeight(weightCell), notes: notes,
            restSeconds: parseRest(notes), supersetWith: parseSuperset(notes)
        )
    }

    static func parseHistory(_ cells: [String]) -> ImportedPlan.HistoryEntry? {
        guard cells.count >= 4,
              let date = dateFormatter.date(from: cells[0]),
              let dayMatch = cells[1].firstMatch(of: /(\d+)/),
              let weight = parseWeight(cells[3])
        else { return nil }
        let scheme = cells.count > 4 ? parseScheme(cells[4]) : nil
        return .init(
            date: date, dayOrder: Int(dayMatch.1) ?? 0, exerciseName: cells[2], weight: weight,
            sets: scheme?.sets, reps: scheme?.repMin
        )
    }

    struct Scheme { var sets: Int; var repMin: Int; var repMax: Int; var perSide: Bool }

    /// "4 × 6-10", "3 × 10 /side", "3 × 8-12 /leg", "3 x 15"
    static func parseScheme(_ text: String) -> Scheme? {
        guard let match = text.firstMatch(of: /(\d+)\s*[×xX*]\s*(\d+)(?:\s*[-–]\s*(\d+))?/) else { return nil }
        let sets = Int(match.1) ?? 0
        let low = Int(match.2) ?? 0
        let high = match.3.flatMap { Int($0) } ?? low
        return Scheme(sets: sets, repMin: low, repMax: high, perSide: text.contains("/side") || text.contains("/leg"))
    }

    /// "205 lb", "15 lb /side", "" -> nil
    static func parseWeight(_ text: String) -> Double? {
        guard let match = text.firstMatch(of: /(\d+(?:\.\d+)?)/) else { return nil }
        return Double(match.1)
    }

    /// "2 min rest" -> 120, "90 s rest" / "90s rest" -> 90
    static func parseRest(_ notes: String) -> Int? {
        let lower = notes.lowercased()
        if let m = lower.firstMatch(of: /(\d+(?:\.\d+)?)\s*min(?:ute)?s?\s*rest/) { return Int((Double(m.1) ?? 0) * 60) }
        if let m = lower.firstMatch(of: /(\d+)\s*s(?:ec(?:ond)?s?)?\s*rest/) { return Int(m.1) }
        return nil
    }

    /// "superset with #4" -> 4
    static func parseSuperset(_ notes: String) -> Int? {
        guard let m = notes.lowercased().firstMatch(of: /superset with #?(\d+)/) else { return nil }
        return Int(m.1)
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    // MARK: Classification

    public struct Classification: Sendable, Equatable {
        public var equipment: Equipment
        public var muscle: Muscle
    }

    /// Best guess from the exercise name; editable in the app.
    public static func classify(_ name: String) -> Classification {
        let n = name.lowercased()
        let has = { (words: [String]) in words.contains { n.contains($0) } }

        let muscle: Muscle =
            if has(["calf"]) { .calves }
            else if has(["leg press", "squat", "lunge", "leg extension"]) { .quads }
            else if has(["romanian", "rdl", "deadlift", "leg curl", "hamstring"]) { .hamstrings }
            else if has(["hip thrust", "glute"]) { .glutes }
            else if has(["crunch", "plank", "ab "]) { .core }
            else if has(["reverse fly", "rear delt", "face pull"]) { .rearDelts }
            else if has(["curl"]) { .biceps }
            else if has(["tricep", "pushdown", "skull", "dip"]) { .triceps }
            else if has(["shoulder press", "lateral raise", "overhead press", "military"]) { .shoulders }
            else if has(["pulldown", "row", "pull-up", "pullup", "chin"]) { .back }
            else if has(["chest", "fly", "bench", "press", "push-up"]) { .chest }
            else { .chest }

        let equipment: Equipment =
            if has(["calf press", "leg press"]) { .plateLoaded }
            else if has(["cable", "pulldown", "pushdown", "face pull"]) { .cable }
            else if n.hasPrefix("db ") || has([" db ", "dumbbell"]) { .dumbbell }
            else if has(["barbell", "bb "]) { .barbell }
            else if has(["machine"]) { .machine }
            else if has(["split squat", "push-up", "pull-up", "dip"]) { .bodyweight }
            else { .other }

        return Classification(equipment: equipment, muscle: muscle)
    }

    // MARK: Writing to SwiftData

    public struct Summary: Sendable, Equatable {
        public var days: Int
        public var slots: Int
        public var sessions: Int
        public var sets: Int
    }

    /// Imports the plan and history. Exercises are matched by name, so running it again on an
    /// existing store reuses exercises but creates new days; call it on an empty store.
    @discardableResult
    public static func importPlan(_ plan: ImportedPlan, into context: ModelContext) throws -> Summary {
        var exercises: [String: Exercise] = [:]
        for existing in try context.fetch(FetchDescriptor<Exercise>()) {
            exercises[existing.name.lowercased()] = existing
        }

        func exercise(named name: String, perSide: Bool) -> Exercise {
            if let found = exercises[name.lowercased()] { return found }
            let guess = classify(name)
            let created = Exercise(name: name, equipment: guess.equipment, perSide: perSide, muscle: guess.muscle)
            context.insert(created)
            exercises[name.lowercased()] = created
            return created
        }

        var dayByOrder: [Int: PlanDay] = [:]
        var slotCount = 0
        for importedDay in plan.days {
            let day = PlanDay(name: importedDay.name, order: importedDay.order)
            context.insert(day)
            dayByOrder[importedDay.order] = day

            // Superset pairs ("superset with #4") get letters A, B, ... in day order.
            var groupForOrder: [Int: String] = [:]
            var nextGroup = UnicodeScalar("A").value
            for slot in importedDay.slots {
                guard let partner = slot.supersetWith else { continue }
                if let existing = groupForOrder[slot.order] ?? groupForOrder[partner] {
                    groupForOrder[slot.order] = existing
                    groupForOrder[partner] = existing
                } else {
                    let letter = String(UnicodeScalar(nextGroup)!)
                    nextGroup += 1
                    groupForOrder[slot.order] = letter
                    groupForOrder[partner] = letter
                }
            }

            for (index, importedSlot) in importedDay.slots.enumerated() {
                let order = importedSlot.order > 0 ? importedSlot.order : index + 1
                let slot = PlanSlot(
                    day: day,
                    exercise: exercise(named: importedSlot.exerciseName, perSide: importedSlot.perSide),
                    order: order, sets: importedSlot.sets, repMin: importedSlot.repMin, repMax: importedSlot.repMax,
                    // The notes column only feeds rest and superset parsing; its text isn't kept.
                    notes: "", restSeconds: importedSlot.restSeconds ?? 90,
                    supersetGroup: groupForOrder[importedSlot.order], targetWeight: importedSlot.weight
                )
                context.insert(slot)
                slotCount += 1
            }
        }

        // History: one session per (date, day); weight-only entries become a single set with no reps.
        var sessions: [String: WorkoutSession] = [:]
        var setCount = 0
        let calendar = Calendar.beock
        for entry in plan.history {
            guard let day = dayByOrder[entry.dayOrder] else { continue }
            let key = "\(entry.dayOrder)-\(GymNoteImporter.dateFormatter.string(from: entry.date))"
            let session: WorkoutSession
            if let existing = sessions[key] {
                session = existing
            } else {
                // Noon avoids time zone edge cases when bucketing into weeks.
                let start = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: entry.date) ?? entry.date
                session = WorkoutSession(day: day, startedAt: start)
                session.endedAt = start.addingTimeInterval(3600)
                context.insert(session)
                sessions[key] = session
            }

            let slot = day.slots.first { $0.displayName.caseInsensitiveCompare(entry.exerciseName) == .orderedSame }
                ?? archivedSlot(named: entry.exerciseName, on: day, context: context, exercise: exercise(named:perSide:))

            let setTotal = entry.sets ?? 1
            for number in 1...max(setTotal, 1) {
                let log = SetLog(
                    session: session, slot: slot, setNumber: number, weight: entry.weight, reps: entry.reps,
                    completedAt: session.startedAt.addingTimeInterval(Double(setCount) * 60)
                )
                context.insert(log)
                setCount += 1
            }
        }

        // Plan weights were edited when the note was exported, which is newer than any history row.
        for day in dayByOrder.values {
            for slot in day.slots where slot.targetWeight != nil {
                slot.targetWeightSetAt = .now
            }
        }

        try context.save()
        return Summary(days: dayByOrder.count, slots: slotCount, sessions: sessions.count, sets: setCount)
    }

    /// A history row for an exercise no longer in that day's plan: keep it on an archived slot.
    private static func archivedSlot(
        named name: String, on day: PlanDay, context: ModelContext,
        exercise: (String, Bool) -> Exercise
    ) -> PlanSlot {
        let slot = PlanSlot(
            day: day, exercise: exercise(name, false), order: (day.slots.map(\.order).max() ?? 0) + 1,
            sets: 3, repMin: 8, repMax: 12
        )
        slot.archived = true
        context.insert(slot)
        return slot
    }
}
