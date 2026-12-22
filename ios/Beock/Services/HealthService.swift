import BeockKit
import Foundation
import HealthKit
import SwiftData

/// Reads daily summaries from HealthKit into `DailyHealth` (which syncs), and writes a finished
/// workout when the phone is the one recording it (see `PhoneWatchBridge.recordFinishedWorkout`).
@Observable
final class HealthService {
    private let store = HKHealthStore()
    private(set) var series: HealthSeries = [:]
    private(set) var isRefreshing = false
    var lastError: String?

    /// Whether Health access has been given. Health never says which data can be read, so this is
    /// the permission to save workouts.
    enum Connection { case notConnected, connected, denied }
    private(set) var connection = Connection.notConnected

    init() { updateConnection() }

    func updateConnection() {
        guard isAvailable else { return }
        connection = switch store.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingAuthorized: .connected
        case .sharingDenied: .denied
        default: .notConnected
        }
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var readTypes: Set<HKObjectType> {
        [
            HKQuantityType(.bodyMass), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKQuantityType(.vo2Max),
            HKQuantityType(.heartRate), HKObjectType.workoutType(),
        ]
    }

    private var shareTypes: Set<HKSampleType> { [HKObjectType.workoutType(), HKQuantityType(.workoutEffortScore)] }

    func requestAuthorization() async {
        guard isAvailable else { return }
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
        } catch {
            lastError = error.localizedDescription
        }
        updateConnection()
    }

    /// Once Health is connected, asks for types added since (such as the effort score). Health
    /// only prompts for types not decided yet, so this asks once and never re-asks.
    func requestNewTypesIfConnected() async {
        guard isAvailable,
              store.authorizationStatus(for: HKObjectType.workoutType()) != .notDetermined,
              store.authorizationStatus(for: HKQuantityType(.workoutEffortScore)) == .notDetermined
        else { return }
        await requestAuthorization()
    }

    /// Load cached values from the store so the UI has data before HealthKit answers.
    func loadCached(context: ModelContext) {
        guard let rows = try? context.fetch(FetchDescriptor<DailyHealth>()) else { return }
        var out: HealthSeries = [:]
        for row in rows {
            guard let metric = row.metric else { continue }
            out[metric, default: [:]][row.day] = row.value
        }
        series = out
    }

    /// Query the last `days` days of every metric and upsert `DailyHealth` rows that changed.
    func refresh(days: Int = 90, context: ModelContext) async {
        updateConnection()
        guard isAvailable, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let calendar = Calendar.beock
        let end = Date.now
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: end)) else { return }

        var fresh: HealthSeries = [:]
        for metric in HealthMetric.allCases {
            do {
                fresh[metric] = try await values(for: metric, from: start, to: end, calendar: calendar)
            } catch {
                // Missing permission or no data for one metric shouldn't block the others.
                continue
            }
        }

        let existing = (try? context.fetch(FetchDescriptor<DailyHealth>())) ?? []
        var byKey = Dictionary(uniqueKeysWithValues: existing.map { ($0.key, $0) })
        for (metric, values) in fresh {
            for (day, value) in values {
                let key = "\(metric.rawValue):\(day)"
                if let row = byKey[key] {
                    if abs(row.value - value) > 0.001 {
                        row.value = value
                        row.updatedAt = .now
                        row.needsSync = true
                    }
                } else {
                    let row = DailyHealth(metric: metric, day: day, value: value)
                    context.insert(row)
                    byKey[key] = row
                }
            }
        }
        try? context.save()
        loadCached(context: context)
    }

    private func values(for metric: HealthMetric, from start: Date, to end: Date, calendar: Calendar) async throws -> [String: Double] {
        let (identifier, unit, options): (HKQuantityTypeIdentifier, HKUnit, HKStatisticsOptions) = switch metric {
        case .bodyMass: (.bodyMass, .pound(), .mostRecent)
        case .restingHeartRate: (.restingHeartRate, .count().unitDivided(by: .minute()), .discreteAverage)
        case .heartRateVariability: (.heartRateVariabilitySDNN, .secondUnit(with: .milli), .discreteAverage)
        case .steps: (.stepCount, .count(), .cumulativeSum)
        case .activeEnergy: (.activeEnergyBurned, .kilocalorie(), .cumulativeSum)
        case .vo2Max: (.vo2Max, HKUnit(from: "ml/kg*min"), .discreteAverage)
        }

        let type = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: HKSamplePredicate.quantitySample(type: type, predicate: predicate),
            options: options,
            anchorDate: calendar.startOfDay(for: start),
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var out: [String: Double] = [:]
        collection.enumerateStatistics(from: start, to: end) { stats, _ in
            let quantity: HKQuantity? = switch options {
            case .cumulativeSum: stats.sumQuantity()
            case .mostRecent: stats.mostRecentQuantity()
            default: stats.averageQuantity()
            }
            if let quantity { out[Self.dayKey(stats.startDate, calendar: calendar)] = quantity.doubleValue(for: unit) }
        }
        return out
    }

    /// Writes a finished workout, limited to the time actually lifting (HealthWorkoutPolicy):
    /// nothing without sets, never past the last set plus a cool-down, never over four hours.
    /// Skipped when Health already has a workout in that time, so it is never doubled.
    @discardableResult
    func saveWorkout(startedAt: Date, endedAt: Date, setTimes: [Date]) async -> HKWorkout? {
        guard isAvailable,
              let window = HealthWorkoutPolicy.window(startedAt: startedAt, endedAt: endedAt, setTimes: setTimes)
        else { return nil }
        if await hasWorkout(overlapping: window) { return nil }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: window.start)
            try await builder.endCollection(at: window.end)
            return try await builder.finishWorkout()
        } catch {
            lastError = error.localizedDescription
            builder.discardWorkout()
            return nil
        }
    }

    /// Attaches a 1-10 effort rating to a workout, as the Workout app does, so it shows in Fitness.
    func saveEffort(_ score: Int, for workout: HKWorkout) async {
        let sample = HKQuantitySample(
            type: HKQuantityType(.workoutEffortScore),
            quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: Double(min(max(score, 1), 10))),
            start: workout.startDate, end: workout.endDate
        )
        do {
            try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func hasWorkout(overlapping window: DateInterval) async -> Bool {
        let overlap = HKQuery.predicateForSamples(withStart: window.start, end: window.end, options: [])
        let query = HKSampleQueryDescriptor(predicates: [.workout(overlap)], sortDescriptors: [], limit: 1)
        let found = (try? await query.result(for: store)) ?? []
        return !found.isEmpty
    }

    /// Heart rate during a workout, from the watch's samples in Health.
    struct HeartSummary {
        var average: Int
        var max: Int
        var min: Int
        /// One averaged point per minute, for the chart.
        var points: [(date: Date, bpm: Double)]
    }

    func heartRate(from start: Date, to end: Date) async -> HeartSummary? {
        guard isAvailable, end > start else { return nil }
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate),
                                         predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let unit = HKUnit.count().unitDivided(by: .minute())
        guard let samples = try? await query.result(for: store), !samples.isEmpty else { return nil }
        let values = samples.map { ($0.startDate, $0.quantity.doubleValue(for: unit)) }
        let bpm = values.map(\.1)
        let byMinute = Dictionary(grouping: values) { Int($0.0.timeIntervalSince(start) / 60) }
        let points = byMinute.keys.sorted().map { minute in
            let group = byMinute[minute]!.map(\.1)
            return (start.addingTimeInterval(Double(minute) * 60), group.reduce(0, +) / Double(group.count))
        }
        return HeartSummary(
            average: Int((bpm.reduce(0, +) / Double(bpm.count)).rounded()),
            max: Int(bpm.max()!.rounded()), min: Int(bpm.min()!.rounded()), points: points
        )
    }

    static func dayKey(_ date: Date, calendar: Calendar = .beock) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
