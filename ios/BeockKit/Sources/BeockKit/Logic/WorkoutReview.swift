import Foundation

/// A short review of one finished workout, computed from the sets (never AI text): for each
/// exercise, reps or weight up or down against the time before, and one suggestion that follows the
/// double-progression rule.
public struct WorkoutReview: Sendable, Hashable {
    public enum Trend: Sendable, Hashable {
        case up, down, same, new
    }

    public struct Line: Sendable, Hashable, Identifiable {
        public var id: UUID
        public var exercise: String
        public var trend: Trend
        /// "+3 reps", "205 → 210 lb", "Same reps", "First time".
        public var change: String
    }

    /// "Up on 3 of 4", "Matched last time"...
    public var headline: String
    public var lines: [Line]
    /// One thing to do next time, or nil when there's nothing to say.
    public var suggestion: String?

    public init(session: SessionInfo, snapshot: TrainingSnapshot) {
        var lines: [Line] = []
        var ready: (slot: SlotInfo, weight: Double)?
        var worstDrop: (slot: SlotInfo, reps: Int, weight: Double)?
        var closest: (slot: SlotInfo, missing: Int, weight: Double)?

        let slotIDs = Set(session.sets.compactMap(\.slotID))
        let slots = snapshot.slots.filter { slotIDs.contains($0.id) }.sorted { $0.order < $1.order }
        for slot in slots {
            let current = session.sets.filter { $0.slotID == slot.id }.sorted { $0.setNumber < $1.setNumber }
            let logged = current.filter { $0.reps != nil }
            guard !logged.isEmpty else { continue }
            let weight = logged.map(\.weight).max() ?? 0
            let reps = logged.compactMap(\.reps).reduce(0, +)

            if Progression.allSetsHitTop(slot.target, lastSession: logged.map { LoggedSet(weight: $0.weight, reps: $0.reps) }),
               ready == nil {
                ready = (slot, weight)
            } else {
                let needed = slot.sets * slot.repMax - logged.prefix(slot.sets).compactMap(\.reps).reduce(0, +)
                if needed > 0, closest.map({ needed < $0.missing }) ?? true { closest = (slot, needed, weight) }
            }

            let previous = snapshot.history(for: slot.id)
                .last { $0.session.startedAt < session.startedAt }?
                .sets.filter { $0.reps != nil } ?? []
            guard !previous.isEmpty else {
                lines.append(Line(id: slot.id, exercise: slot.exerciseName, trend: .new, change: "First time"))
                continue
            }
            let lastWeight = previous.map(\.weight).max() ?? 0
            let lastReps = previous.compactMap(\.reps).reduce(0, +)
            let line: Line
            if weight > lastWeight + 0.01 {
                line = Line(id: slot.id, exercise: slot.exerciseName, trend: .up,
                            change: "\(Self.lb(lastWeight)) → \(Self.lb(weight)) lb")
            } else if weight < lastWeight - 0.01 {
                line = Line(id: slot.id, exercise: slot.exerciseName, trend: .down,
                            change: "\(Self.lb(lastWeight)) → \(Self.lb(weight)) lb")
            } else if reps != lastReps {
                let diff = reps - lastReps
                line = Line(id: slot.id, exercise: slot.exerciseName, trend: diff > 0 ? .up : .down,
                            change: "\(diff > 0 ? "+" : "−")\(abs(diff)) rep\(abs(diff) == 1 ? "" : "s")")
                if diff < 0, worstDrop.map({ -diff > $0.reps }) ?? true { worstDrop = (slot, -diff, weight) }
            } else {
                line = Line(id: slot.id, exercise: slot.exerciseName, trend: .same, change: "Same reps")
            }
            lines.append(line)
        }

        self.lines = lines
        let compared = lines.filter { $0.trend != .new }
        let up = compared.filter { $0.trend == .up }.count
        let down = compared.filter { $0.trend == .down }.count
        headline = switch (compared.count, up, down) {
        case (0, _, _): lines.isEmpty ? "No sets with reps" : "First time logged"
        case let (n, u, 0) where u == n: "Up on every lift"
        case (_, 0, 0): "Matched last time"
        case let (n, u, 0): "Up on \(u) of \(n)"
        case let (n, 0, d): "Down on \(d) of \(n)"
        case let (_, u, d): "\(u) up, \(d) down"
        }

        if let ready {
            suggestion = "Next time: \(ready.slot.exerciseName) \(Self.lb(ready.weight)) → "
                + "\(Self.lb(ready.weight + ready.slot.increment)) lb. Every set hit \(ready.slot.repMax)."
        } else if let worstDrop {
            suggestion = "\(worstDrop.slot.exerciseName) slipped \(worstDrop.reps) rep\(worstDrop.reps == 1 ? "" : "s"). "
                + "Stay at \(Self.lb(worstDrop.weight)) lb and match last time."
        } else if let closest {
            suggestion = "\(closest.slot.exerciseName): \(closest.missing) more rep\(closest.missing == 1 ? "" : "s") "
                + "at \(Self.lb(closest.weight)) lb to go up."
        } else {
            suggestion = nil
        }
    }

    static func lb(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
