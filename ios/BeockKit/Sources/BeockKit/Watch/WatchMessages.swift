import Foundation
import SwiftData

// Phone <-> Watch payloads over WatchConnectivity. The phone sends a plan snapshot with prefilled
// weights. While a workout is open, both sides mirror it with WatchLiveSession, so a workout
// started on either device shows up on the other. The watch also queues the completed session
// with transferUserInfo, which is delivered even if the live updates were missed.

public enum WatchKeys {
    public static let plan = "plan"
    public static let session = "session"
    public static let live = "live"
    /// A message asking the other device for its open workout (sent when an app comes to the
    /// front). It may carry the sender's own under `live`; the reply carries the receiver's.
    public static let request = "request"
    /// A `WorkoutEffort` for the device that wrote the workout to Health.
    public static let effort = "effort"
}

/// How hard a finished workout felt, 1 to 10, as in the Workout app. Sent to the device that wrote
/// the workout to Health, which attaches it there.
public struct WorkoutEffort: Codable, Sendable, Hashable {
    public var sessionID: UUID
    public var score: Int

    public init(sessionID: UUID, score: Int) {
        self.sessionID = sessionID
        self.score = min(max(score, 1), 10)
    }

    /// Apple's bands: 1-3 Easy, 4-6 Moderate, 7-8 Hard, 9-10 All Out.
    public static func label(_ score: Int) -> String {
        switch score {
        case ...3: "Easy"
        case 4...6: "Moderate"
        case 7...8: "Hard"
        default: "All Out"
        }
    }
}

public struct WatchSlot: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var sets: Int
    public var repMin: Int
    public var repMax: Int
    public var perSide: Bool
    public var increment: Double
    public var restSeconds: Int
    public var supersetGroup: String?
    public var notes: String
    public var prefill: [SetPrefill]
    public var isIncrease: Bool
    /// Short equipment label shown under the exercise name ("Barbell"); empty when unknown.
    public var equipment: String
    /// Lowest machine setting: weights go baseWeight, + increment, ...
    public var baseWeight: Double

    public init(id: UUID, name: String, sets: Int, repMin: Int, repMax: Int, perSide: Bool, increment: Double,
                restSeconds: Int, supersetGroup: String?, notes: String, prefill: [SetPrefill], isIncrease: Bool,
                equipment: String = "", baseWeight: Double = 0) {
        self.id = id
        self.name = name
        self.sets = sets
        self.repMin = repMin
        self.repMax = repMax
        self.perSide = perSide
        self.increment = increment
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
        self.notes = notes
        self.prefill = prefill
        self.isIncrease = isIncrease
        self.equipment = equipment
        self.baseWeight = baseWeight
    }

    public var weightSteps: WeightSteps { WeightSteps(start: baseWeight, step: increment) }

    /// "3 × 8–12 /side", as PlanSlot.targetLabel.
    public var targetLabel: String {
        let reps = repMin == repMax ? "\(repMin)" : "\(repMin)–\(repMax)"
        return "\(sets) × \(reps)\(perSide ? " /side" : "")"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, sets, repMin, repMax, perSide, increment, restSeconds, supersetGroup, notes, prefill,
             isIncrease, equipment, baseWeight
    }

    /// Fields added after the first release decode with defaults, so an older phone or a cached plan
    /// still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        sets = try c.decode(Int.self, forKey: .sets)
        repMin = try c.decode(Int.self, forKey: .repMin)
        repMax = try c.decode(Int.self, forKey: .repMax)
        perSide = try c.decodeIfPresent(Bool.self, forKey: .perSide) ?? false
        increment = try c.decodeIfPresent(Double.self, forKey: .increment) ?? 5
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 90
        supersetGroup = try c.decodeIfPresent(String.self, forKey: .supersetGroup)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        prefill = try c.decodeIfPresent([SetPrefill].self, forKey: .prefill) ?? []
        isIncrease = try c.decodeIfPresent(Bool.self, forKey: .isIncrease) ?? false
        equipment = try c.decodeIfPresent(String.self, forKey: .equipment) ?? ""
        baseWeight = try c.decodeIfPresent(Double.self, forKey: .baseWeight) ?? 0
    }
}

extension Equipment {
    /// One or two words for the watch, under the exercise name.
    public var shortLabel: String {
        switch self {
        case .machine: "Machine"
        case .cable: "Cable"
        case .dumbbell: "Dumbbell"
        case .barbell: "Barbell"
        case .plateLoaded: "Plate-loaded"
        case .bodyweight: "Bodyweight"
        case .other: ""
        }
    }
}

public struct WatchDay: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var slots: [WatchSlot]

    public init(id: UUID, name: String, slots: [WatchSlot]) {
        self.id = id
        self.name = name
        self.slots = slots
    }
}

public struct WatchPlan: Codable, Sendable, Hashable {
    public var days: [WatchDay]
    public var generatedAt: Date

    public init(days: [WatchDay], generatedAt: Date = .now) {
        self.days = days
        self.generatedAt = generatedAt
    }
}

public struct WatchSet: Codable, Sendable, Hashable, Identifiable {
    /// The phone's SetLog id, so edits and undos on either device land on the same set.
    public var id: UUID
    public var slotID: UUID
    public var setNumber: Int
    public var weight: Double
    public var reps: Int
    public var restSeconds: Int?
    public var completedAt: Date

    public init(id: UUID = UUID(), slotID: UUID, setNumber: Int, weight: Double, reps: Int, restSeconds: Int?,
                completedAt: Date) {
        self.id = id
        self.slotID = slotID
        self.setNumber = setNumber
        self.weight = weight
        self.reps = reps
        self.restSeconds = restSeconds
        self.completedAt = completedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, slotID, setNumber, weight, reps, restSeconds, completedAt
    }

    /// Sets from a watch build without ids get a fresh one.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        slotID = try c.decode(UUID.self, forKey: .slotID)
        setNumber = try c.decode(Int.self, forKey: .setNumber)
        weight = try c.decode(Double.self, forKey: .weight)
        reps = try c.decode(Int.self, forKey: .reps)
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .restSeconds)
        completedAt = try c.decode(Date.self, forKey: .completedAt)
    }
}

/// The open workout, mirrored between phone and watch. Each side sends the whole state after
/// every change; the newer `updatedAt` wins.
public struct WatchLiveSession: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var dayID: UUID
    public var startedAt: Date
    public var sets: [WatchSet]
    /// Rest between sets. While paused the countdown is frozen at `restEndsAt - pausedAt`, and
    /// resuming moves both dates forward by the length of the pause.
    public var restStartedAt: Date?
    public var restEndsAt: Date?
    public var pausedAt: Date?
    /// Paused time before `pausedAt`, left out of the workout clock.
    public var pausedTotal: TimeInterval
    /// Set when the workout is saved. A finished session never reopens.
    public var endedAt: Date?
    public var discarded: Bool
    /// The watch is recording this workout to Health (its heart-rate session is running), so the
    /// watch writes it when it is finished and the phone must not.
    public var trackedOnWatch: Bool
    /// Closed automatically after an hour with nothing logged, not finished by the user. Never
    /// written to Health. Optional so states from before it existed still decode.
    public var abandoned: Bool?
    /// The watch is recording this workout but is too old to save an effort rating with it
    /// (before watchOS 11), so the phone must not ask for one. Optional like `abandoned`.
    public var effortUnsupported: Bool?
    /// Exercise order and set counts changed during this workout. Nil when it follows the plan.
    public var layout: WorkoutLayout?
    public var updatedAt: Date

    public init(id: UUID, dayID: UUID, startedAt: Date, sets: [WatchSet], restStartedAt: Date? = nil,
                restEndsAt: Date? = nil, pausedAt: Date? = nil, pausedTotal: TimeInterval = 0, endedAt: Date? = nil,
                discarded: Bool = false, trackedOnWatch: Bool = false, abandoned: Bool? = nil,
                effortUnsupported: Bool? = nil, layout: WorkoutLayout? = nil, updatedAt: Date = .now) {
        self.id = id
        self.dayID = dayID
        self.startedAt = startedAt
        self.sets = sets
        self.restStartedAt = restStartedAt
        self.restEndsAt = restEndsAt
        self.pausedAt = pausedAt
        self.pausedTotal = pausedTotal
        self.endedAt = endedAt
        self.discarded = discarded
        self.trackedOnWatch = trackedOnWatch
        self.abandoned = abandoned
        self.effortUnsupported = effortUnsupported
        self.layout = layout
        self.updatedAt = updatedAt
    }

    public var isOpen: Bool { endedAt == nil && !discarded }

    /// The user tapped Finish on one of the devices: the only case that is written to Health.
    public var isFinishedByUser: Bool { endedAt != nil && !discarded && abandoned != true }

    /// Too old to adopt: a copy left over from a workout that was never closed.
    public var isStale: Bool { isOpen && startedAt < Date.now.addingTimeInterval(-12 * 3600) }

    /// Equal apart from when it was sent, so a device doesn't echo back what it just received.
    /// Rest times may differ by under a second: the phone keeps rest in whole seconds, and an echo
    /// of that rounding could undo a +15s tapped in the meantime.
    public func sameState(as other: WatchLiveSession) -> Bool {
        var a = self
        var b = other
        a.updatedAt = .distantPast
        b.updatedAt = .distantPast
        if Self.isClose(a.restStartedAt, b.restStartedAt), Self.isClose(a.restEndsAt, b.restEndsAt) {
            b.restStartedAt = a.restStartedAt
            b.restEndsAt = a.restEndsAt
        }
        return a == b
    }

    private static func isClose(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == b }
        return abs(a.timeIntervalSince(b)) < 1
    }

    /// Marks this state as newer than `last`, even if the other device's clock runs ahead.
    public mutating func stamp(after last: WatchLiveSession?) {
        updatedAt = max(.now, last?.updatedAt.addingTimeInterval(0.001) ?? .distantPast)
    }
}

/// Carries a WatchConnectivity reply handler (not Sendable) to the main actor.
public struct UncheckedSendable<Value>: @unchecked Sendable {
    public let value: Value
    public init(_ value: Value) { self.value = value }
}

/// A small set of recent session ids kept in UserDefaults, such as sessions that are closed (so a
/// late copy can't reopen one) or already written to Health (so none is written twice).
public struct RecentSessionIDs {
    private let key: String
    private let defaults: UserDefaults
    private static let limit = 50

    public static let closed = "beock.closedLiveSessions"
    public static let trackedOnWatch = "beock.trackedOnWatch"
    public static let writtenToHealth = "beock.writtenToHealth"
    public static let abandoned = "beock.abandonedSessions"
    public static let effortUnsupported = "beock.effortUnsupported"

    public init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    private var ids: [String] { defaults.stringArray(forKey: key) ?? [] }

    public func contains(_ id: UUID) -> Bool {
        ids.contains(id.uuidString)
    }

    public func insert(_ id: UUID) {
        guard !contains(id) else { return }
        defaults.set(Array((ids + [id.uuidString]).suffix(Self.limit)), forKey: key)
    }

    public func remove(_ id: UUID) {
        guard contains(id) else { return }
        defaults.set(ids.filter { $0 != id.uuidString }, forKey: key)
    }
}

public struct WatchCompletedSession: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var dayID: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var sets: [WatchSet]

    public init(id: UUID = UUID(), dayID: UUID, startedAt: Date, endedAt: Date, sets: [WatchSet]) {
        self.id = id
        self.dayID = dayID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sets = sets
    }
}

extension WatchPlan {
    public init(days: [PlanDay]) {
        self.init(days: days.sorted { $0.order < $1.order }.map { day in
            WatchDay(id: day.id, name: day.name, slots: day.activeSlots.map { slot in
                let advice = slot.advice()
                return WatchSlot(
                    id: slot.id, name: slot.displayName, sets: slot.sets, repMin: slot.repMin, repMax: slot.repMax,
                    perSide: slot.exercise?.perSide ?? false, increment: slot.exercise?.increment ?? 5,
                    restSeconds: slot.restSeconds, supersetGroup: slot.supersetGroup, notes: slot.notes,
                    prefill: advice.prefill, isIncrease: advice.isIncrease,
                    equipment: slot.exercise?.equipment.shortLabel ?? "",
                    baseWeight: slot.exercise?.baseWeight ?? 0
                )
            })
        })
    }
}

extension WatchCompletedSession {
    /// The same workout as a closed live state, so it can be merged into a session the phone
    /// already mirrors.
    public var liveState: WatchLiveSession {
        WatchLiveSession(id: id, dayID: dayID, startedAt: startedAt, sets: sets, endedAt: endedAt,
                         updatedAt: endedAt)
    }

    /// Store a session recorded on the watch. Idempotent on the session id.
    @discardableResult
    public func insert(into context: ModelContext) throws -> WorkoutSession? {
        let sessionID = id
        let existing = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID }))
        guard existing.isEmpty else { return nil }
        let dayID = self.dayID
        let day = try context.fetch(FetchDescriptor<PlanDay>(predicate: #Predicate { $0.id == dayID })).first
        let slots = Dictionary(uniqueKeysWithValues: (day?.slots ?? []).map { ($0.id, $0) })

        let session = WorkoutSession(id: id, day: day, startedAt: startedAt)
        session.endedAt = endedAt
        context.insert(session)
        for set in sets {
            let log = SetLog(session: session, slot: slots[set.slotID], setNumber: set.setNumber, weight: set.weight,
                             reps: set.reps, restSeconds: set.restSeconds, completedAt: set.completedAt)
            context.insert(log)
        }
        try context.save()
        return session
    }
}

extension WatchLiveSession {
    /// The phone's copy of a stored session. Rest and pause live in the phone's rest timer, so the
    /// caller passes them. Nil when the session has no plan day.
    public init?(session: WorkoutSession, restStartedAt: Date? = nil, restEndsAt: Date? = nil, pausedAt: Date? = nil,
                 pausedTotal: TimeInterval = 0) {
        guard let dayID = session.day?.id else { return nil }
        self.init(
            id: session.id, dayID: dayID, startedAt: session.startedAt,
            sets: session.orderedSets.map { set in
                // A set whose slot is gone keeps a stable placeholder, so the watch doesn't drop it.
                WatchSet(id: set.id, slotID: set.slot?.id ?? set.id, setNumber: set.setNumber, weight: set.weight,
                         reps: set.reps ?? 0, restSeconds: set.restSeconds, completedAt: set.completedAt)
            },
            restStartedAt: restStartedAt, restEndsAt: restEndsAt, pausedAt: pausedAt, pausedTotal: pausedTotal,
            endedAt: session.endedAt, layout: session.layout.isEmpty ? nil : session.layout,
            updatedAt: session.updatedAt
        )
    }

    /// Writes this state into the store: creates the session if needed and makes its sets match
    /// (same ids, weights and reps; sets the other device removed are deleted). A discarded state
    /// deletes the session. Returns the session, or nil when there is none left.
    @discardableResult
    public func apply(to context: ModelContext) throws -> WorkoutSession? {
        let sessionID = id
        let found = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })).first
        if discarded {
            if let found {
                context.deleteSynced(found)
                try context.save()
            }
            return nil
        }

        let session: WorkoutSession
        if let found {
            session = found
        } else {
            let dayID = self.dayID
            let day = try context.fetch(FetchDescriptor<PlanDay>(predicate: #Predicate { $0.id == dayID })).first
            session = WorkoutSession(id: id, day: day, startedAt: startedAt)
            context.insert(session)
        }

        let slots = Dictionary((session.day?.slots ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var existing = Dictionary(session.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = found == nil
        for set in sets {
            if let log = existing.removeValue(forKey: set.id) {
                guard log.weight != set.weight || log.reps != set.reps || log.setNumber != set.setNumber else { continue }
                log.weight = set.weight
                log.reps = set.reps
                log.setNumber = set.setNumber
                log.touch()
            } else {
                context.insert(SetLog(id: set.id, session: session, slot: slots[set.slotID], setNumber: set.setNumber,
                                      weight: set.weight, reps: set.reps, restSeconds: set.restSeconds,
                                      completedAt: set.completedAt))
            }
            changed = true
        }
        for removed in existing.values {
            context.deleteSynced(removed)
            changed = true
        }
        // The queued copy of a finished workout carries no layout: keep the one already here.
        let newLayout = layout ?? WorkoutLayout()
        if isOpen || layout != nil, session.layout != newLayout {
            session.layout = newLayout
            changed = true
        }
        if let endedAt, session.endedAt == nil {
            session.endedAt = endedAt
            changed = true
        }
        if changed {
            session.touch()
            try context.save()
        }
        return session
    }
}
