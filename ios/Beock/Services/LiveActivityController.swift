import ActivityKit
import Foundation

/// Starts, updates and ends the workout Live Activity. One activity per open session; it survives
/// minimizing the session and relaunching the app (found again by session id). It is removed as
/// soon as the workout stops, however it stops.
@MainActor
enum LiveActivityController {
    typealias State = WorkoutActivityAttributes.ContentState

    private static var lastState: [String: State] = [:]
    /// Sessions whose activity was ended, so a late update from a closing screen can't start a
    /// new one that nothing would end.
    private static var ended: Set<String> = []

    /// Starts the activity for this session if needed, otherwise pushes the new state.
    static func update(sessionID: UUID, dayName: String, state: State) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let id = sessionID.uuidString
        guard !ended.contains(id), lastState[id] != state else { return }
        lastState[id] = state

        // Stale once rest is over, so the widget can say "Next Set" even if the app is asleep.
        let content = ActivityContent(state: state, staleDate: state.isResting && state.pausedAt == nil ? state.restEnd : nil)
        if activity(for: id) != nil {
            Task { await Self.update(id: id, content: content) }
        } else {
            let attributes = WorkoutActivityAttributes(sessionID: id, dayName: dayName)
            _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    /// Removes the activity right away: the workout was finished or discarded, here or on the watch.
    static func end(sessionID: UUID) {
        let id = sessionID.uuidString
        lastState[id] = nil
        ended.insert(id)
        Task { await Self.end(id: id, content: nil, policy: .immediate) }
    }

    /// Ends activities whose session is no longer open (finished on another device, deleted,
    /// signed out, or the app was killed before it could end them).
    static func endAll(except openSessionID: UUID? = nil) {
        let ids = Activity<WorkoutActivityAttributes>.activities.map(\.attributes.sessionID)
        for id in ids where id != openSessionID?.uuidString {
            lastState[id] = nil
            ended.insert(id)
            Task { await Self.end(id: id, content: nil, policy: .immediate) }
        }
    }

    // Activity isn't Sendable, so these look it up off the main actor where they use it.

    @concurrent
    private nonisolated static func update(id: String, content: ActivityContent<State>) async {
        guard let activity = Activity<WorkoutActivityAttributes>.activities.first(where: { $0.attributes.sessionID == id })
        else { return }
        await activity.update(content)
    }

    @concurrent
    private nonisolated static func end(id: String, content: ActivityContent<State>?, policy: ActivityUIDismissalPolicy) async {
        guard let activity = Activity<WorkoutActivityAttributes>.activities.first(where: { $0.attributes.sessionID == id })
        else { return }
        await activity.end(content, dismissalPolicy: policy)
    }

    private static func activity(for id: String) -> Activity<WorkoutActivityAttributes>? {
        Activity<WorkoutActivityAttributes>.activities.first { $0.attributes.sessionID == id }
    }
}
