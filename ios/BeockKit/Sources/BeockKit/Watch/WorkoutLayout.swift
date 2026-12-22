import Foundation

/// Changes made to one workout while it is open: its exercise order and how many sets each
/// exercise gets. The plan itself is not touched.
public struct WorkoutLayout: Codable, Sendable, Hashable {
    /// Slot ids in workout order. Empty means plan order; slots not listed go last.
    public var order: [UUID]
    /// Set counts that differ from the plan.
    public var sets: [UUID: Int]

    public static let maxSets = 12

    public init(order: [UUID] = [], sets: [UUID: Int] = [:]) {
        self.order = order
        self.sets = sets
    }

    public var isEmpty: Bool { order.isEmpty && sets.isEmpty }

    public func ordered<Slot>(_ slots: [Slot], id: (Slot) -> UUID) -> [Slot] {
        guard !order.isEmpty else { return slots }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return slots.enumerated()
            .sorted { (rank[id($0.element)] ?? .max, $0.offset) < (rank[id($1.element)] ?? .max, $1.offset) }
            .map(\.element)
    }

    public func setCount(for id: UUID, planned: Int) -> Int { sets[id] ?? planned }

    /// The counts a slot can be given: never fewer than the sets already logged, or than one.
    public static func allowedSets(done: Int) -> ClosedRange<Int> {
        let low = max(done, 1)
        return low...max(low, maxSets)
    }

    /// Adds or removes sets, within `allowedSets`. A count back at the plan's is dropped.
    public mutating func adjustSets(for id: UUID, by change: Int, planned: Int, done: Int) {
        let allowed = Self.allowedSets(done: done)
        let count = min(max(setCount(for: id, planned: planned) + change, allowed.lowerBound), allowed.upperBound)
        sets[id] = count == planned ? nil : count
    }
}

extension WorkoutSession {
    public var layout: WorkoutLayout {
        get { layoutData.flatMap { try? JSONDecoder().decode(WorkoutLayout.self, from: $0) } ?? WorkoutLayout() }
        set { layoutData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// The day's exercises in the order of this workout.
    public var orderedSlots: [PlanSlot] {
        layout.ordered(day?.activeSlots ?? []) { $0.id }
    }

    /// Sets to do in this workout, which may differ from the plan's.
    public func setCount(for slot: PlanSlot) -> Int {
        layout.setCount(for: slot.id, planned: slot.sets)
    }
}
