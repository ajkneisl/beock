import BeockKit
import SwiftUI
import WatchKit

@main
struct BeockWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            DayListView()
                .environment(delegate.store)
                .environment(delegate.workout)
        }
    }
}

/// Owns the workout recording and the store, so watchOS can hand back a recording that was still
/// running when the app quit (crash, update or relaunch) before any view exists.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    let workout = WorkoutManager()
    lazy var store = WatchStore(workout: workout)

    /// watchOS relaunched the app because a recording was still running. Reattach it to the open
    /// workout, or stop and throw it away if there is none: it must not keep counting.
    func handleActiveWorkoutRecovery() {
        store.recoverRecording()
    }
}
