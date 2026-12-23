import BeockKit
import SwiftUI
import WatchKit

/// Fitness-style custom strength workout. Swipe between controls, the current set (or rest), and
/// heart rate. Tap a tile and turn the Crown to change it; Done (or double tap) logs the set.
struct WatchSessionView: View {
    @Environment(WatchStore.self) private var store
    @Bindable var model: WatchSessionModel

    @State private var page = Page.main
    @State private var confirmEnd = false
    @State private var showList = false
    /// Bumped when the exercise list closes, to rebuild the main page: after a sheet, watchOS leaves
    /// the reps and weight tiles on screen but no longer lets them take focus or the Crown.
    @State private var listCloses = 0

    enum Page: Hashable { case controls, main, metrics }

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ControlsPage(model: model, onEnd: { confirmEnd = true }, onAction: { page = .main })
                    .tag(Page.controls)
                MainPage(model: model, onFinish: save)
                    .id(listCloses)
                    .tag(Page.main)
                MetricsPage(model: model)
                    .tag(Page.metrics)
            }
            .tabViewStyle(.page)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    WorkoutCapsule(text: capsuleText, paused: model.isPaused)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showList = true } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .foregroundStyle(WatchTheme.volt)
                    .accessibilityLabel("Exercises")
                }
            }
        }
        .interactiveDismissDisabled()
        .sheet(isPresented: $showList, onDismiss: { listCloses += 1 }) {
            WatchExerciseListSheet(model: model) { index in
                model.focus(index: index)
                page = .main
            }
        }
        .confirmationDialog("End workout?", isPresented: $confirmEnd) {
            Button("Save") { save() }
                .disabled(model.logged.isEmpty)
            Button("Discard", role: .destructive) { store.discard() }
        }
    }

    private var capsuleText: String {
        guard let slot = model.focusedSlot, !model.isComplete else { return "" }
        return "\(model.nextSetNumber)/\(slot.sets)"
    }

    private func save() {
        store.finish()
    }

}

// MARK: Main page

private struct MainPage: View {
    var model: WatchSessionModel
    var onFinish: () -> Void

    var body: some View {
        if model.isComplete && !model.isResting {
            CompletePage(model: model, onFinish: onFinish)
        } else if model.isResting {
            RestPage(model: model)
        } else if let slot = model.focusedSlot {
            SetPage(model: model, slot: slot)
        } else {
            Text("No exercises.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct SetPage: View {
    @Bindable var model: WatchSessionModel
    var slot: WatchSlot

    enum Field: Hashable { case reps, weight }
    @FocusState private var focused: Field?
    @State private var repsCrown: Double = 0
    @State private var weightCrown: Double = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ElapsedTimerText(model: model)
                Text(slot.name)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
                if !slot.equipment.isEmpty {
                    Text(slot.equipment)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    ValueTile(label: "REPS", value: "\(model.draftReps)", unit: nil,
                              selected: focused == .reps)
                        .focusable()
                        .focused($focused, equals: .reps)
                        .digitalCrownRotation($repsCrown, from: -1000, through: 1000, by: 1, sensitivity: .low,
                                              isContinuous: true, isHapticFeedbackEnabled: true)
                        .onChange(of: repsCrown) { old, new in
                            step(Int(new.rounded()) - Int(old.rounded())) { model.adjustReps(by: $0) }
                        }
                        .onTapGesture { focused = focused == .reps ? nil : .reps }

                    ValueTile(label: slot.perSide ? "PER SIDE" : "WEIGHT", value: model.draftWeight.watchWeight,
                              unit: "lbs", selected: focused == .weight,
                              badge: slot.isIncrease && model.sets(for: slot).isEmpty)
                        .focusable()
                        .focused($focused, equals: .weight)
                        .digitalCrownRotation($weightCrown, from: -1000, through: 1000, by: 1, sensitivity: .low,
                                              isContinuous: true, isHapticFeedbackEnabled: true)
                        .onChange(of: weightCrown) { old, new in
                            step(Int(new.rounded()) - Int(old.rounded())) { model.adjustWeight(by: $0) }
                        }
                        .onTapGesture { focused = focused == .weight ? nil : .weight }
                }
                .focusEffectDisabled()
                .padding(.top, 5)

                Text("Next: \(model.nextUp)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 3)

                Button {
                    focused = nil
                    model.log()
                    WKInterfaceDevice.current().play(.success)
                } label: {
                    Label("Done", systemImage: "checkmark")
                }
                .buttonStyle(VoltCapsuleButtonStyle())
                .doubleTapAction()
                .padding(.top, 6)

                SetCountRow(model: model, slot: slot)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func step(_ steps: Int, _ apply: (Int) -> Void) {
        guard steps != 0 else { return }
        apply(steps)
    }
}

/// "REPS / 6" tile in volt on dark green, like Fitness. Selected tiles get a volt outline.
private struct ValueTile: View {
    var label: String
    var value: String
    var unit: String?
    var selected: Bool
    var badge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if badge {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 9, weight: .heavy))
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
                    .background(WatchTheme.volt.opacity(selected ? 0.45 : 0.25), in: .circle)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .foregroundStyle(WatchTheme.volt)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? WatchTheme.volt.opacity(0.32) : WatchTheme.voltFill,
                    in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(WatchTheme.volt, lineWidth: selected ? 2 : 0)
        }
        .contentShape(.rect)
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// "− 4 sets +" under the main button: how many sets this exercise gets, in this workout only.
private struct SetCountRow: View {
    var model: WatchSessionModel
    var slot: WatchSlot

    var body: some View {
        HStack(spacing: 6) {
            button("minus", "Remove set", change: -1)
            Text(slot.sets == 1 ? "1 set" : "\(slot.sets) sets")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            button("plus", "Add set", change: 1)
        }
        .padding(.top, 6)
    }

    private func button(_ symbol: String, _ label: String, change: Int) -> some View {
        let enabled = model.canAdjustSets(of: slot, by: change)
        return Button {
            model.adjustSets(of: slot, by: change)
            WKInterfaceDevice.current().play(.click)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(WatchTheme.volt)
                .frame(width: 48, height: 36)
                .background(WatchTheme.voltFill, in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

private struct RestPage: View {
    var model: WatchSessionModel

    var body: some View {
        // Only the clock and the bar redraw on the timer, so a tap on a button is never cut short.
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    Text(Int(model.restRemaining(at: context.date).rounded(.up)).watchClock)
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WatchTheme.timer)
                }
                Text("Recovery")
                    .font(.system(size: 22, weight: .semibold))
                if let next = model.focusedSlot {
                    Text("Next: \(next.name)")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    ProgressView(value: model.restProgress(at: context.date))
                        .tint(WatchTheme.volt)
                }
                .padding(.vertical, 6)

                HStack(spacing: 6) {
                    Button("+15s") {
                        model.extendRest(by: 15)
                        WKInterfaceDevice.current().play(.click)
                    }
                    .buttonStyle(TileCapsuleButtonStyle())
                    Button("Skip") { model.stopRest() }
                        .buttonStyle(VoltCapsuleButtonStyle())
                        .doubleTapAction()
                }

                if let next = model.focusedSlot {
                    SetCountRow(model: model, slot: next)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct CompletePage: View {
    var model: WatchSessionModel
    var onFinish: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ElapsedTimerText(model: model)
                Text("All sets done")
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(model.logged.count) sets")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Button(action: onFinish) {
                    Label("Finish", systemImage: "checkmark")
                }
                .buttonStyle(VoltCapsuleButtonStyle())
                .doubleTapAction()
                .padding(.top, 8)

                if let slot = model.focusedSlot {
                    Text(slot.name)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.top, 8)
                    SetCountRow(model: model, slot: slot)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: Controls and metrics

private struct ControlsPage: View {
    @Environment(WorkoutManager.self) private var workout
    var model: WatchSessionModel
    var onEnd: () -> Void
    var onAction: () -> Void

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                ControlButton(title: "End", systemImage: "xmark", tint: .red, action: onEnd)
                ControlButton(title: model.isPaused ? "Resume" : "Pause",
                              systemImage: model.isPaused ? "play.fill" : "pause.fill",
                              tint: WatchTheme.timer) {
                    if model.isPaused {
                        model.resume()
                        workout.resume()
                    } else {
                        model.pause()
                        workout.pause()
                    }
                    onAction()
                }
            }
            GridRow {
                ControlButton(title: "Skip", systemImage: "forward.end.fill", tint: WatchTheme.volt) {
                    model.skipExercise()
                    onAction()
                }
                .disabled(model.isComplete)
                ControlButton(title: "Undo", systemImage: "arrow.uturn.backward", tint: .gray) {
                    model.undoLast()
                    onAction()
                }
                .disabled(model.logged.isEmpty)
            }
        }
    }
}

private struct ControlButton: View {
    var title: String
    var systemImage: String
    var tint: Color
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(tint.opacity(0.25), in: .rect(cornerRadius: 22, style: .continuous))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}

private struct MetricsPage: View {
    @Environment(WorkoutManager.self) private var workout
    var model: WatchSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ElapsedTimerText(model: model)
            Metric(value: workout.heartRate.map { "\(Int($0))" } ?? "--", unit: "BPM", tint: WatchTheme.heart,
                   systemImage: "heart.fill")
            Metric(value: "\(Int(workout.activeEnergy))", unit: "CAL", tint: WatchTheme.energy)
            Metric(value: "\(model.logged.count)/\(model.totalSets)", unit: "SETS", tint: WatchTheme.volt)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct Metric: View {
    var value: String
    var unit: String
    var tint: Color
    var systemImage: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .monospacedDigit()
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 16))
                    .foregroundStyle(tint)
            }
            Text(unit)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: Button styles

/// Full-width volt capsule with black text: the one action on the screen.
struct VoltCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(WatchTheme.volt.opacity(isEnabled ? 1 : 0.4), in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Secondary capsule on the dark-green tile fill.
struct TileCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(WatchTheme.volt)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(WatchTheme.voltFill, in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
