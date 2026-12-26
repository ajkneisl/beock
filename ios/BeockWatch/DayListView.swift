import BeockKit
import SwiftUI

struct DayListView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Group {
                if let plan = store.plan, !plan.days.isEmpty {
                    List {
                        if let model = store.session {
                            Button {
                                store.isShowingSession = true
                            } label: {
                                ResumeRow(model: model)
                            }
                            .listItemTint(WatchTheme.accentFill)
                        }
                        ForEach(plan.days) { day in
                            Button {
                                store.start(day: day)
                            } label: {
                                DayRow(day: day)
                            }
                            .listItemTint(WatchTheme.raised)
                            .disabled(store.session != nil)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone")
                            .font(.title2)
                            .foregroundStyle(WatchTheme.accent)
                        Text("Open Beock on iPhone to send your plan.")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)
                }
            }
            .navigationTitle("Beock")
            // Also opens (and closes) when the workout is started or ended on the phone.
            // Closing the screen keeps the workout going; Resume or reopening the app brings it back.
            // After Finish the same cover shows the effort rating, then closes.
            .fullScreenCover(isPresented: Binding(
                get: { store.isShowingSession || store.effortPrompt != nil },
                set: { shown in
                    guard !shown else { return }
                    store.isShowingSession = false
                    if store.effortPrompt != nil { store.rateEffort(nil) }
                }
            )) {
                if let model = store.session {
                    WatchSessionView(model: model)
                } else if store.effortPrompt != nil {
                    EffortView { store.rateEffort($0) }
                }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.becameActive() }
        }
    }
}

/// The open workout, at the top of the list when its screen was closed.
private struct ResumeRow: View {
    var model: WatchSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Workout", systemImage: "figure.strengthtraining.traditional")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WatchTheme.accent)
            Text(model.day.name)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
            Text("\(model.logged.count)/\(model.totalSets) sets · Resume")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }
}

private struct DayRow: View {
    var day: WatchDay

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(WatchTheme.accent)
                .frame(width: 30, height: 30)
                .background(WatchTheme.accentFill, in: WatchTheme.smallShape)
                .padding(.bottom, 2)
            Text(day.name)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text("\(day.slots.count) \(day.slots.count == 1 ? "exercise" : "exercises") · ~\(day.estimatedMinutes) min")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

extension WatchSessionModel: Identifiable {}
