import BeockKit
import Foundation
import HealthKit

/// Runs an HKWorkoutSession so the app stays alive, heart rate streams, and the workout is saved to
/// Health. The watch is the only place Beock writes workouts to Health.
@Observable
final class WorkoutManager: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    private(set) var heartRate: Double?
    private(set) var activeEnergy: Double = 0
    private(set) var isRunning = false
    var lastError: String?

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        var share: Set<HKSampleType> = [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned)]
        if #available(watchOS 11, *) { share.insert(HKQuantityType(.workoutEffortScore)) }
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKObjectType.workoutType()]
        do {
            try await store.requestAuthorization(toShare: share, read: read)
        } catch {
            lastError = error.localizedDescription
        }
    }

    @ObservationIgnored private var isStarting = false
    /// The Beock workout this recording belongs to. A recording is only ever saved for its own
    /// workout, so one left running by a lost workout can't be ended as part of the next.
    @ObservationIgnored private var workoutID: UUID?

    /// Starts recording for this workout, or picks up its recording after the app relaunched.
    /// A recording that belongs to anything else is thrown away, never saved.
    func start(for id: UUID, startedAt: Date) async {
        guard HKHealthStore.isHealthDataAvailable(), !isStarting else { return }
        if isRunning, workoutID == id { return }
        isStarting = true
        defer { isStarting = false }
        if isRunning { discard() }
        await requestAuthorization()
        if let recovered = try? await store.recoverActiveWorkoutSession() {
            // Ours only if it began with this workout; an older one is left over from another.
            if let begun = recovered.startDate, begun >= startedAt.addingTimeInterval(-5 * 60) {
                attach(recovered)
                workoutID = id
                isRunning = true
                return
            }
            recovered.end()
            recovered.associatedWorkoutBuilder().discardWorkout()
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            attach(session)
            workoutID = id
            heartRate = nil
            activeEnergy = 0
            let start = Date.now
            session.startActivity(with: start)
            try await builder?.beginCollection(at: start)
            isRunning = true
        } catch {
            lastError = error.localizedDescription
            discard()
        }
    }

    /// Whether this workout's recording is running, so the watch (not the phone) writes it.
    func isRecording(for id: UUID) -> Bool { isRunning && workoutID == id }

    /// Throws away a recording still running after a crash when no workout is open.
    func discardLeftover() async {
        guard !isRunning, !isStarting, HKHealthStore.isHealthDataAvailable(),
              let leftover = try? await store.recoverActiveWorkoutSession(),
              // A workout may have started while waiting: then this could be its own recording.
              !isRunning, !isStarting else { return }
        leftover.stopActivity(with: .now)
        leftover.end()
        leftover.associatedWorkoutBuilder().discardWorkout()
    }

    private func attach(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
    }

    /// Saves the recording to Health, cut to the time actually lifting (HealthWorkoutPolicy).
    /// When the policy refuses it, or the recording isn't this workout's, it is discarded instead.
    @discardableResult
    func finish(workout id: UUID, startedAt: Date, setTimes: [Date]) async -> HKWorkout? {
        guard let session, let builder else { return nil }
        guard workoutID == id,
              let window = HealthWorkoutPolicy.window(startedAt: startedAt, endedAt: .now, setTimes: setTimes),
              let begun = builder.startDate,
              // A recording that started long before the first set would carry those idle hours.
              begun >= window.start.addingTimeInterval(-HealthWorkoutPolicy.lead),
              window.end > begun
        else {
            discard()
            return nil
        }
        session.end()
        var saved: HKWorkout?
        do {
            try await builder.endCollection(at: window.end)
            saved = try await builder.finishWorkout()
        } catch {
            lastError = error.localizedDescription
            builder.discardWorkout()
        }
        clear()
        return saved
    }

    /// Whether this watch can attach effort ratings to its workouts. Health has them from watchOS 11.
    static var canSaveEffort: Bool {
        if #available(watchOS 11, *) { true } else { false }
    }

    /// Attaches a 1-10 effort rating to a saved workout, as the Workout app does.
    func saveEffort(_ score: Int, for workout: HKWorkout) async {
        guard #available(watchOS 11, *) else { return }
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

    func pause() { session?.pause() }

    func resume() { session?.resume() }

    /// Ends without saving anything to Health.
    func discard() {
        session?.end()
        builder?.discardWorkout()
        clear()
    }

    private func clear() {
        session = nil
        builder = nil
        workoutID = nil
        isRunning = false
    }

    private func update(heartRate: Double?, energy: Double?) {
        if let heartRate { self.heartRate = heartRate }
        if let energy { activeEnergy = energy }
    }

    // MARK: HKWorkoutSessionDelegate

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.lastError = message }
    }

    // MARK: HKLiveWorkoutBuilderDelegate

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        var bpm: Double?
        var kcal: Double?
        if collectedTypes.contains(HKQuantityType(.heartRate)) {
            bpm = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?
                .mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        }
        if collectedTypes.contains(HKQuantityType(.activeEnergyBurned)) {
            kcal = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?
                .sumQuantity()?.doubleValue(for: .kilocalorie())
        }
        Task { @MainActor in self.update(heartRate: bpm, energy: kcal) }
    }
}
