import Foundation

public struct LoggedSet: Sendable, Hashable, Codable {
    public var weight: Double
    public var reps: Int?

    public init(weight: Double, reps: Int?) {
        self.weight = weight
        self.reps = reps
    }
}

public struct ProgressionTarget: Sendable, Hashable {
    public var sets: Int
    public var repMin: Int
    public var repMax: Int
    public var increment: Double

    public init(sets: Int, repMin: Int, repMax: Int, increment: Double) {
        self.sets = sets
        self.repMin = repMin
        self.repMax = repMax
        self.increment = increment
    }
}

public struct SetPrefill: Sendable, Hashable, Codable {
    public var weight: Double?
    public var reps: Int

    public init(weight: Double?, reps: Int) {
        self.weight = weight
        self.reps = reps
    }
}

/// The weights a machine can actually be set to: `start`, then up in `step`s (25, 40, 55... for a
/// stack that starts at 25 with 15 lb plates). A start of 0 is the usual plates-and-dumbbells case.
public struct WeightSteps: Sendable, Hashable {
    public var start: Double
    public var step: Double

    public init(start: Double, step: Double) {
        self.start = max(0, start)
        self.step = max(step, 0.5)
    }

    /// The nearest weight on the steps, never below the start.
    public func snap(_ weight: Double) -> Double {
        guard weight > start else { return start }
        return start + ((weight - start) / step).rounded() * step
    }

    /// `count` steps up (or down, when negative) from `weight`, never below the start.
    public func moved(_ weight: Double, by count: Int) -> Double {
        max(start, snap(weight) + Double(count) * step)
    }

    /// Every weight from the start through `top`, for a picker.
    public func values(through top: Double) -> [Double] {
        Array(stride(from: start, through: max(top, start), by: step))
    }
}

public struct ProgressionAdvice: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// Every set hit the top of the range last time: add one increment, drop to the bottom.
        case increase(from: Double, to: Double)
        /// Keep the weight and try to beat last session's reps.
        case hold
        /// Weight is known but reps were never logged (imported history).
        case repsUnknown
        /// Never done and no working weight set.
        case firstTime
    }

    public var kind: Kind
    public var prefill: [SetPrefill]

    public var isIncrease: Bool {
        if case .increase = kind { return true }
        return false
    }
}

/// Double progression: stay at a weight until every set reaches the top of the rep range, then
/// go up one increment and drop to the bottom of the range.
public enum Progression {
    public static func allSetsHitTop(_ target: ProgressionTarget, lastSession: [LoggedSet]) -> Bool {
        let withReps = lastSession.compactMap(\.reps)
        guard withReps.count == lastSession.count, withReps.count >= target.sets else { return false }
        return withReps.allSatisfy { $0 >= target.repMax }
    }

    /// The working weight: the latest logged weight, unless the plan's target weight was set later
    /// (e.g. the user bumped it in the editor without logging).
    public static func currentWeight(
        latestLog: (weight: Double, date: Date)?, target: (weight: Double, date: Date)?
    ) -> Double? {
        switch (latestLog, target) {
        case let (log?, target?): target.date > log.date ? target.weight : log.weight
        case let (log?, nil): log.weight
        case let (nil, target?): target.weight
        case (nil, nil): nil
        }
    }

    /// - Parameter isPlanned: `currentWeight` was set in the plan after the last session, so it is
    ///   already the next weight: nothing is added on top.
    public static func advise(
        _ target: ProgressionTarget, lastSession: [LoggedSet], currentWeight: Double?, isPlanned: Bool = false
    ) -> ProgressionAdvice {
        let count = max(target.sets, 1)

        if !isPlanned, allSetsHitTop(target, lastSession: lastSession) {
            let top = lastSession.map(\.weight).max() ?? currentWeight ?? 0
            let from = max(top, currentWeight ?? top)
            let next = from + target.increment
            return ProgressionAdvice(
                kind: .increase(from: from, to: next),
                prefill: Array(repeating: SetPrefill(weight: next, reps: target.repMin), count: count)
            )
        }

        guard let weight = currentWeight ?? lastSession.last?.weight else {
            return ProgressionAdvice(
                kind: .firstTime,
                prefill: Array(repeating: SetPrefill(weight: nil, reps: target.repMin), count: count)
            )
        }

        let hasReps = !lastSession.isEmpty && lastSession.allSatisfy { $0.reps != nil }
        let lastTop = lastSession.map(\.weight).max()
        // A newer plan weight than what was lifted last time resets reps to the bottom.
        guard hasReps, lastTop == weight else {
            return ProgressionAdvice(
                kind: hasReps ? .hold : .repsUnknown,
                prefill: Array(repeating: SetPrefill(weight: weight, reps: target.repMin), count: count)
            )
        }

        let prefill = (0..<count).map { index in
            let source = index < lastSession.count ? lastSession[index] : lastSession[lastSession.count - 1]
            return SetPrefill(weight: source.weight, reps: min(max(source.reps ?? target.repMin, 1), target.repMax))
        }
        return ProgressionAdvice(kind: .hold, prefill: prefill)
    }

    /// Epley estimate; with unknown reps, falls back to the bottom of the rep range.
    public static func estimatedOneRepMax(weight: Double, reps: Int) -> Double {
        reps <= 1 ? weight : weight * (1 + Double(reps) / 30)
    }
}
