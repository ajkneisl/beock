import BeockKit
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppState.self) private var appState
    @Environment(AppSettings.self) private var settings
    @Environment(HealthService.self) private var health
    @Environment(SyncService.self) private var sync
    @Environment(ReviewService.self) private var reviews
    @Environment(PhoneWatchBridge.self) private var watch
    @Environment(RestTimer.self) private var restTimer

    var body: some View {
        @Bindable var appState = appState
        TabView(selection: $appState.selectedTab) {
            Tab("Summary", systemImage: "heart.text.square.fill", value: .summary) {
                SummaryView()
            }
            Tab("Train", systemImage: "dumbbell.fill", value: .train) {
                PlanView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: .history) {
                HistoryView()
            }
        }
        .fullScreenCover(item: $appState.activeSession) { session in
            SessionView(session: session)
        }
        // Health/Fitness look: black canvas with dark cards everywhere.
        .preferredColorScheme(.dark)
        .onOpenURL { appState.handle(url: $0, context: context) }
        .task {
            // A workout started on the watch opens here.
            watch.appState = appState
            watch.restTimer = restTimer
            watch.health = health
            appState.onClosed = { [weak watch] in watch?.sendClosure($0) }
            health.loadCached(context: context)
            reviews.loadCached(context: context)
            appState.resumeIfNeeded(context: context)
            LiveActivityController.endAll(except: appState.activeSession?.id)
            // Last, so a permission prompt never holds up reopening the workout.
            await health.requestNewTypesIfConnected()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            // Opening the app goes back to the open workout, and catches up with the watch.
            appState.resumeIfNeeded(context: context)
            // Clear any activity whose workout stopped while the app was away.
            LiveActivityController.endAll(except: appState.activeSession?.id)
            watch.syncWithWatch()
            Task {
                await health.refresh(context: context)
                await sync.syncNow(context: context, settings: settings)
                watch.sendPlan(context: context)
            }
        }
    }
}
