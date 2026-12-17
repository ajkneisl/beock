import Foundation
import UIKit
import UserNotifications

/// Rest between sets (a countdown to `targetSeconds`) plus the workout pause state, which freezes
/// both the workout clock and the rest countdown. When rest runs out it ends itself with a strong
/// haptic if the app is open (on any screen), or a time-sensitive notification if it isn't.
@Observable
final class RestTimer {
    private(set) var startedAt: Date?
    private(set) var targetSeconds: Int = 90
    private static let notificationID = "beock.rest"
    /// Off when the watch follows the workout: it taps the wrist itself, so the phone's
    /// notification would only buzz a second time.
    @ObservationIgnored private var notifies = true
    @ObservationIgnored private var endTask: Task<Void, Never>?

    private(set) var workoutPausedAt: Date?
    private(set) var workoutPausedTotal: TimeInterval = 0
    private var workoutID: UUID?

    var isRunning: Bool { startedAt != nil }
    var isWorkoutPaused: Bool { workoutPausedAt != nil }

    // MARK: Rest

    func start(target: Int, notify: Bool = true) {
        resumeWorkout()
        notifies = notify
        startedAt = .now
        targetSeconds = target
        scheduleNotification(after: target)
        scheduleEnd()
    }

    func stop() {
        startedAt = nil
        cancelNotification()
        scheduleEnd()
    }

    /// Adds time to the current rest.
    func extend(by seconds: Int) {
        guard isRunning else { return }
        targetSeconds += seconds
        if !isWorkoutPaused { scheduleNotification(after: remaining()) }
        scheduleEnd()
    }

    /// Ends the rest on time with a haptic, whatever screen is showing. Waits while paused.
    private func scheduleEnd() {
        endTask?.cancel()
        guard let startedAt, workoutPausedAt == nil else { return }
        let end = startedAt.addingTimeInterval(TimeInterval(targetSeconds))
        endTask = Task { [weak self] in
            let wait = end.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self, self.startedAt == startedAt, !self.isWorkoutPaused else { return }
            self.stop()
            Self.playRestOver()
        }
    }

    /// A success buzz then a heavy thump, so it's felt in a pocket. Only plays while the app is
    /// in front; otherwise the notification buzzes.
    private static func playRestOver() {
        guard UIApplication.shared.applicationState == .active else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }

    func elapsed(at date: Date = .now) -> Int {
        guard let startedAt else { return 0 }
        let end = workoutPausedAt.map { min($0, date) } ?? date
        return max(0, Int(end.timeIntervalSince(startedAt)))
    }

    func remaining(at date: Date = .now) -> Int {
        max(0, targetSeconds - elapsed(at: date))
    }

    // MARK: Workout pause

    /// Resets pause bookkeeping when a different session is opened.
    func attach(workout id: UUID) {
        guard workoutID != id else { return }
        workoutID = id
        workoutPausedAt = nil
        workoutPausedTotal = 0
    }

    func pauseWorkout() {
        guard workoutPausedAt == nil else { return }
        workoutPausedAt = .now
        cancelNotification()
        scheduleEnd()
    }

    func resumeWorkout() {
        guard let pausedAt = workoutPausedAt else { return }
        let paused = Date.now.timeIntervalSince(pausedAt)
        workoutPausedTotal += paused
        workoutPausedAt = nil
        if let startedAt {
            self.startedAt = startedAt.addingTimeInterval(paused)
            scheduleNotification(after: remaining())
        }
        scheduleEnd()
    }

    func toggleWorkoutPause() {
        isWorkoutPaused ? resumeWorkout() : pauseWorkout()
    }

    /// Takes the rest and pause state the watch sent. Rest is a countdown from `restStartedAt` to
    /// `restEndsAt`, frozen while paused. The phone's own reminder is dropped when the rest changed
    /// there, since the watch taps the wrist itself.
    func sync(workout id: UUID, restStartedAt: Date?, restEndsAt: Date?, pausedAt: Date?, pausedTotal: TimeInterval) {
        attach(workout: id)
        var newStart: Date?
        var newTarget = targetSeconds
        if let restStartedAt, let restEndsAt {
            newStart = restStartedAt
            newTarget = max(0, Int(restEndsAt.timeIntervalSince(restStartedAt).rounded()))
        }
        let restChanged = switch (startedAt, newStart) {
        case (nil, nil): false
        case let (old?, new?): abs(old.timeIntervalSince(new)) >= 1 || newTarget != targetSeconds
        default: true
        }
        if restChanged || (pausedAt != nil) != isWorkoutPaused { cancelNotification() }
        startedAt = newStart
        targetSeconds = newTarget
        workoutPausedAt = pausedAt
        workoutPausedTotal = pausedTotal
        scheduleEnd()
    }

    /// Active workout time, excluding pauses.
    func workoutElapsed(since start: Date, at date: Date = .now) -> TimeInterval {
        let end = workoutPausedAt.map { min($0, date) } ?? date
        return max(0, end.timeIntervalSince(start) - workoutPausedTotal)
    }

    // MARK: Notifications

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private func cancelNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    private func scheduleNotification(after seconds: Int) {
        cancelNotification()
        guard notifies, seconds > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Next set."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger)
        )
    }
}

extension Int {
    /// 95 -> "1:35"
    var clockString: String { String(format: "%d:%02d", self / 60, self % 60) }
}
