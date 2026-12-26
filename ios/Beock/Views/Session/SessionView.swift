import BeockKit
import SwiftData
import SwiftUI

/// Live workout logging: one exercise at a time
/// filling the screen (set chips, tall rep and weight tiles), and a floating bar with pause, the
/// elapsed clock and the next button.
struct SessionView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(AppSettings.self) private var settings
    @Environment(SyncService.self) private var sync
    @Environment(RestTimer.self) private var restTimer
    @Environment(PhoneWatchBridge.self) private var watch

    @Bindable var session: WorkoutSession
    @State private var focusedSlotID: UUID?
    @State private var draftWeight: Double = 0
    @State private var draftReps: Int = 8
    @State private var skipped: Set<UUID> = []
    @State private var editingSet: SetLog?
    @State private var entry: SessionEntryField?
    @State private var showList = false
    @State private var confirmFinish = false
    @State private var confirmDiscard = false
    @State private var summary: SessionSummary?
    /// Finished on this phone (not on the watch), so the effort rating is asked here.
    @State private var finishedHere = false
    @State private var page = 0

    private var slots: [PlanSlot] { session.orderedSlots }
    private var focusedSlot: PlanSlot? { slots.first { $0.id == focusedSlotID } }
    private var isResting: Bool { restTimer.isRunning }
    private var readyToFinish: Bool {
        !isResting && !session.sets.isEmpty && nextIncompleteSlot(after: nil) == nil
    }

    /// What the Lock Screen / Dynamic Island shows. Built only from stable values (no `.now`), so
    /// it changes only when something on screen does.
    private var liveActivityState: WorkoutActivityAttributes.ContentState? {
        guard summary == nil, let slot = focusedSlot else { return nil }
        let restEnd = restTimer.startedAt.map { $0.addingTimeInterval(TimeInterval(restTimer.targetSeconds)) }
        return .init(
            exerciseName: slot.displayName,
            equipment: slot.exercise.map { SessionEquipment.name($0.equipment) } ?? "",
            setNumber: min(session.sets(for: slot).count + 1, session.setCount(for: slot)),
            setCount: session.setCount(for: slot),
            reps: draftReps,
            weight: draftWeight,
            perSide: slot.exercise?.perSide == true,
            setsDone: session.sets.count,
            setsTotal: max(session.sets.count, slots.filter { !skipped.contains($0.id) }.reduce(0) { $0 + session.setCount(for: $1) }),
            elapsedStart: session.startedAt.addingTimeInterval(restTimer.workoutPausedTotal),
            restStart: restTimer.startedAt,
            restEnd: restEnd,
            pausedAt: restTimer.workoutPausedAt,
            next: isResting ? "Next: \(slot.displayName)" : nextLabel(after: slot),
            allDone: readyToFinish
        )
    }

    /// The workout as the watch mirrors it.
    private var liveState: WatchLiveSession? {
        let restEnd = restTimer.startedAt.map { $0.addingTimeInterval(TimeInterval(restTimer.targetSeconds)) }
        return WatchLiveSession(session: session, restStartedAt: restTimer.startedAt, restEndsAt: restEnd,
                                pausedAt: restTimer.workoutPausedAt, pausedTotal: restTimer.workoutPausedTotal)
    }

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            if let summary {
                SessionSummaryView(
                    summary: summary,
                    onEffort: finishedHere && watch.canRateEffort(session.id) ? { [id = session.id] score in watch.recordEffort(sessionID: id, score: score) } : nil
                ) { appState.activeSession = nil }
            } else {
                workout
            }
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("Finish workout?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") { finish() }
        } message: {
            Text(finishMessage)
        }
        .confirmationDialog("Discard workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { discard() }
        }
        .sheet(item: $editingSet) { set in
            EditSetSheet(set: set)
                .presentationDetents([.height(300)])
        }
        .sheet(isPresented: $showList) {
            SessionExerciseListSheet(
                slots: slots,
                session: session,
                focusedSlotID: focusedSlotID,
                skipped: skipped,
                weightFor: plannedWeight,
                onJump: { slot in
                    skipped.remove(slot.id)
                    focus(slot)
                    page = 0
                },
                onToggleSkip: toggleSkip,
                onMove: moveExercises
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $entry) { field in
            entrySheet(field)
                .presentationDetents([.height(320)])
        }
        .onAppear {
            restTimer.attach(workout: session.id)
            watch.restoreTimer(for: session.id)
            if focusedSlotID == nil { focus(nextIncompleteSlot(after: nil) ?? slots.first) }
            Task { await RestTimer.requestPermission() }
        }
        .onChange(of: liveState, initial: true) { _, state in
            if let state { watch.sendLive(state) }
        }
        .onChange(of: watch.remoteSetsRevision) { followWatch() }
        .onChange(of: session.layout.sets) { leaveFinishedExercise() }
        .onChange(of: session.endedAt) { _, ended in
            // Finished on the watch.
            if ended != nil, summary == nil { showFinished() }
        }
        .onChange(of: liveActivityState, initial: true) { _, state in
            guard let state else { return }
            LiveActivityController.update(sessionID: session.id, dayName: session.day?.name ?? "Workout", state: state)
        }
    }

    // MARK: Layout

    private var workout: some View {
        VStack(spacing: 0) {
            topBar
            TabView(selection: $page) {
                mainPage.tag(0)
                SessionSetLogPage(slot: focusedSlot, session: session) { editingSet = $0 }
                    .tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Minimize", systemImage: "chevron.down") { appState.activeSession = nil }
                if let slot = focusedSlot, !isResting {
                    Button("Skip Exercise", systemImage: "forward") { toggleSkip(slot) }
                }
                Button("Discard", systemImage: "trash", role: .destructive) { confirmDiscard = true }
            } label: {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 50, height: 50)
                    .background(Theme.accentFill, in: Theme.controlShape)
            }

            Spacer(minLength: 0)

            HStack(spacing: 16) {
                stat("\(session.sets.count)", "sets")
                stat(volume.formatted(.number.notation(.compactName)), "lb")
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            .background(Theme.raised, in: Theme.controlShape)

            Spacer(minLength: 0)

            Button { confirmFinish = true } label: {
                Text("End")
                    .font(.headline)
                    .foregroundStyle(.red)
                    .frame(width: 64, height: 50)
                    .background(Theme.raised, in: Theme.controlShape)
            }
            .disabled(session.sets.isEmpty)
            .opacity(session.sets.isEmpty ? 0.4 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func stat(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: 24, weight: .semibold))
                .monospacedDigit()
            Text(unit.uppercased())
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder
    private var mainPage: some View {
        if isResting {
            SessionRestPanel(
                nextSlot: readyToFinishAfterRest ? nil : focusedSlot,
                session: session,
                nextWeight: draftWeight,
                nextReps: draftReps,
                onExtend: { restTimer.extend(by: 15) },
                onSkip: { restTimer.stop() }
            )
        } else if let slot = focusedSlot {
            SessionExercisePanel(
                slot: slot,
                session: session,
                isSkipped: skipped.contains(slot.id),
                weight: $draftWeight,
                reps: $draftReps,
                nextLabel: nextLabel(after: slot),
                onEdit: { entry = $0 },
                onEditSet: { editingSet = $0 },
                onAdjustSets: { adjustSets(slot, by: $0) },
                onList: { showList = true }
            )
        } else {
            VStack(spacing: 12) {
                Spacer()
                Text("No exercises")
                    .font(.title2.weight(.semibold))
                Button("Discard", role: .destructive) { confirmDiscard = true }
                    .font(.headline)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var readyToFinishAfterRest: Bool { nextIncompleteSlot(after: nil) == nil }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button { restTimer.toggleWorkoutPause() } label: {
                Image(systemName: restTimer.isWorkoutPaused ? "play.fill" : "pause.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(Theme.raised, in: Theme.controlShape)
            }
            .accessibilityLabel(restTimer.isWorkoutPaused ? "Resume" : "Pause")

            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: restTimer.isWorkoutPaused)) { context in
                Text(ElapsedFormat.string(restTimer.workoutElapsed(since: session.startedAt, at: context.date)))
                    .font(.system(size: 40, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(restTimer.isWorkoutPaused ? Theme.timer : .primary)
                    .frame(maxWidth: .infinity)
            }

            Button(action: advance) {
                Image(systemName: readyToFinish ? "flag.checkered" : "arrow.right")
                    .font(.title.weight(.bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 64, height: 64)
                    .background(Theme.accent, in: Theme.controlShape)
            }
            .accessibilityLabel(readyToFinish ? "Finish" : isResting ? "Skip rest" : "Log set")
            .disabled(focusedSlot == nil && !isResting)
        }
        .padding(8)
        .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline) }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func entrySheet(_ field: SessionEntryField) -> some View {
        switch field {
        case .reps:
            SessionWheelEntrySheet(
                unit: "reps",
                values: Array(0...60).map(Double.init),
                value: Binding(get: { Double(draftReps) }, set: { draftReps = Int($0) })
            )
        case .weight:
            SessionWheelEntrySheet(unit: weightUnit, values: weightValues, value: $draftWeight)
        }
    }

    private var weightUnit: String { focusedSlot?.exercise?.perSide == true ? "lb/side" : "lb" }

    /// The weights the machine can be set to, from its starting weight.
    private var weightValues: [Double] {
        let steps = focusedSlot?.exercise?.weightSteps ?? WeightSteps(start: 0, step: 5)
        var values = steps.values(through: max(1000, draftWeight + steps.step * 10))
        if !values.contains(draftWeight) { values.append(draftWeight); values.sort() }
        return values
    }

    // MARK: Derived text

    private var volume: Double {
        session.sets.reduce(0) { $0 + $1.weight * Double($1.reps ?? 0) }
    }

    private var finishMessage: String {
        let missed = slots.filter { session.sets(for: $0).isEmpty }.map(\.displayName)
        let base = "\(session.sets.count) sets"
        return missed.isEmpty ? base : base + ". Not logged: " + missed.joined(separator: ", ")
    }

    private func nextLabel(after slot: PlanSlot) -> String {
        let doneAfterThis = session.sets(for: slot).count + 1
        if let partner = supersetPartner(of: slot),
           session.sets(for: partner).count < min(doneAfterThis, session.setCount(for: partner)) {
            return "Next: \(partner.displayName)"
        }
        let remainingElsewhere = slots.contains {
            $0.id != slot.id && !skipped.contains($0.id) && session.sets(for: $0).count < session.setCount(for: $0)
        }
        if doneAfterThis >= session.setCount(for: slot) && !remainingElsewhere { return "Next: Finish" }
        return slot.restSeconds > 0 ? "Next: Recovery \(slot.restSeconds.clockString)" : "Next: No rest"
    }

    /// Weight shown for a slot in the list: the draft if focused, else what was logged or advised.
    private func plannedWeight(_ slot: PlanSlot) -> Double? {
        if slot.id == focusedSlotID { return draftWeight }
        if let last = session.sets(for: slot).last { return last.weight }
        return slot.advice(excluding: session).prefill.first?.weight
    }

    // MARK: Actions

    private func advance() {
        restTimer.resumeWorkout()
        if isResting {
            restTimer.stop()
            return
        }
        if readyToFinish {
            confirmFinish = true
            return
        }
        guard let slot = focusedSlot else { return }
        log(slot)
    }

    private func toggleSkip(_ slot: PlanSlot) {
        if skipped.contains(slot.id) {
            skipped.remove(slot.id)
            return
        }
        skipped.insert(slot.id)
        if slot.id == focusedSlotID, let next = nextIncompleteSlot(after: slot) {
            focus(next)
        }
    }

    /// Adds or removes a set for this workout only; the plan keeps its count.
    private func adjustSets(_ slot: PlanSlot, by change: Int) {
        session.layout.adjustSets(for: slot.id, by: change, planned: slot.sets, done: session.sets(for: slot).count)
        try? context.save()
    }

    /// Reorders this workout only.
    private func moveExercises(from source: IndexSet, to destination: Int) {
        var ids = slots.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        session.layout.order = ids == session.day?.activeSlots.map(\.id) ? [] : ids
        try? context.save()
    }

    /// Set counts changed, here or on the watch: if the exercise on screen has none left, go to
    /// one that does. With none left anywhere there is nothing to rest for.
    private func leaveFinishedExercise() {
        guard summary == nil, session.isActive else { return }
        guard let next = nextIncompleteSlot(after: focusedSlot) else {
            if isResting { restTimer.stop() }
            return
        }
        if let slot = focusedSlot, session.sets(for: slot).count >= session.setCount(for: slot) { focus(next) }
    }

    private func focus(_ slot: PlanSlot?) {
        focusedSlotID = slot?.id
        loadDraft()
    }

    /// Prefill: within the session follow what you just did; otherwise use the progression advice.
    private func loadDraft() {
        guard let slot = focusedSlot else { return }
        let done = session.sets(for: slot)
        let advice = slot.advice(excluding: session)
        let index = min(done.count, max(advice.prefill.count - 1, 0))
        let prefill = advice.prefill.indices.contains(index)
            ? advice.prefill[index] : SetPrefill(weight: nil, reps: slot.repMin)
        draftWeight = done.last?.weight ?? prefill.weight ?? slot.exercise?.baseWeight ?? 0
        draftReps = prefill.reps
    }

    private func log(_ slot: PlanSlot) {
        let now = Date.now
        let previous = session.sets.map(\.completedAt).max()
        let rest = previous.map { Int(now.timeIntervalSince($0)) }.flatMap { $0 < 15 * 60 ? $0 : nil }
        let set = SetLog(
            session: session, slot: slot, setNumber: session.sets(for: slot).count + 1,
            weight: draftWeight, reps: draftReps, restSeconds: rest, completedAt: now
        )
        context.insert(set)
        session.touch()
        try? context.save()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        page = 0

        let allLogged = session.sets(for: slot).count >= session.setCount(for: slot) && nextIncompleteSlot(after: slot) == nil
        // No rest before a superset partner, when everything is logged, or when the plan has none.
        if partnerBehind(slot) != nil || allLogged || slot.restSeconds <= 0 {
            restTimer.stop()
        } else {
            restTimer.start(target: slot.restSeconds, notify: !watch.isTrackedOnWatch(session.id))
        }
        focusAfterSet(of: slot)
    }

    /// Where the workout goes after a set of `slot`, logged here or on the watch: the superset partner
    /// if it's behind, the next exercise once this one is done, otherwise the next set.
    private func focusAfterSet(of slot: PlanSlot) {
        if let partner = partnerBehind(slot) {
            focus(partner)
        } else if session.sets(for: slot).count >= session.setCount(for: slot) {
            focus(nextIncompleteSlot(after: slot) ?? slot)
        } else if let group = slot.supersetGroup, let first = slots.first(where: { $0.supersetGroup == group }) {
            focus(first)
        } else {
            focus(slot)
        }
    }

    /// The superset partner, when it has fewer sets done than `slot` and some left.
    private func partnerBehind(_ slot: PlanSlot) -> PlanSlot? {
        guard let partner = supersetPartner(of: slot) else { return nil }
        let due = min(session.sets(for: slot).count, session.setCount(for: partner))
        return session.sets(for: partner).count < due ? partner : nil
    }

    private func supersetPartner(of slot: PlanSlot) -> PlanSlot? {
        guard let group = slot.supersetGroup else { return nil }
        let members = slots.filter { $0.supersetGroup == group }
        guard let index = members.firstIndex(where: { $0.id == slot.id }) else { return nil }
        return members.count > 1 ? members[(index + 1) % members.count] : nil
    }

    private func nextIncompleteSlot(after slot: PlanSlot?) -> PlanSlot? {
        let start = slot.flatMap { s in slots.firstIndex { $0.id == s.id } }.map { $0 + 1 } ?? 0
        let ordered = Array(slots[start...]) + Array(slots[..<start])
        return ordered.first { !skipped.contains($0.id) && session.sets(for: $0).count < session.setCount(for: $0) }
    }

    /// The watch logged, edited or undid a set: move to where the workout is now, using the same
    /// rules as logging here.
    private func followWatch() {
        guard summary == nil, session.isActive else { return }
        guard let slot = session.orderedSets.last?.slot, slots.contains(where: { $0.id == slot.id }) else {
            focus(nextIncompleteSlot(after: nil) ?? slots.first)
            return
        }
        page = 0
        focusAfterSet(of: slot)
    }

    /// The watch saved the workout (and recorded it to Health): show the summary here as well.
    private func showFinished() {
        let active = restTimer.workoutElapsed(since: session.startedAt, at: session.endedAt ?? .now)
        restTimer.stop()
        restTimer.resumeWorkout()
        summary = SessionSummary(session: session, slots: slots, duration: active)
        LiveActivityController.end(sessionID: session.id)
        Task {
            await sync.syncNow(context: context, settings: settings)
            watch.sendPlan(context: context)
        }
    }

    private func finish() {
        let active = restTimer.workoutElapsed(since: session.startedAt)
        restTimer.stop()
        restTimer.resumeWorkout()
        session.endedAt = .now
        session.touch()
        try? context.save()
        finishedHere = true
        summary = SessionSummary(session: session, slots: slots, duration: active)
        LiveActivityController.end(sessionID: session.id)
        // Finished by the user: written to Health once, by the watch if it is recording this
        // workout, otherwise here.
        watch.recordFinishedWorkout(id: session.id, startedAt: session.startedAt, endedAt: session.endedAt ?? .now,
                                    setTimes: session.sets.map(\.completedAt))
        Task {
            await sync.syncNow(context: context, settings: settings)
            watch.sendPlan(context: context)
        }
    }

    private func discard() {
        if var state = liveState {
            state.discarded = true
            watch.sendLive(state)
        }
        LiveActivityController.end(sessionID: session.id)
        restTimer.stop()
        restTimer.resumeWorkout()
        context.deleteSynced(session)
        try? context.save()
        appState.activeSession = nil
    }
}

enum SessionEntryField: String, Identifiable {
    case reps, weight
    var id: String { rawValue }
}

// MARK: - Exercise

/// One exercise filling the screen: name and tags, a chip per set, then two tall tiles for reps
/// and weight with big +/- targets, and what comes next.
private struct SessionExercisePanel: View {
    var slot: PlanSlot
    var session: WorkoutSession
    var isSkipped: Bool
    @Binding var weight: Double
    @Binding var reps: Int
    var nextLabel: String
    var onEdit: (SessionEntryField) -> Void
    var onEditSet: (SetLog) -> Void
    var onAdjustSets: (Int) -> Void
    var onList: () -> Void

    private var steps: WeightSteps { slot.exercise?.weightSteps ?? WeightSteps(start: 0, step: 5) }
    private var perSide: Bool { slot.exercise?.perSide == true }

    var body: some View {
        let done = session.sets(for: slot)
        let setCount = session.setCount(for: slot)
        let advice = slot.advice(excluding: session)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.displayName)
                        .font(.system(size: 34, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    HStack(spacing: 8) {
                        if let exercise = slot.exercise {
                            Text(SessionEquipment.name(exercise.equipment))
                                .foregroundStyle(Theme.accent)
                        }
                        if let group = slot.supersetGroup {
                            SessionTag(text: "SS \(group)", tint: Theme.violet)
                        }
                        if case let .increase(from, to) = advice.kind, done.isEmpty {
                            SessionTag(text: "+\((to - from).weightString) lb", tint: Theme.accent, symbol: "arrow.up")
                        }
                        if isSkipped {
                            SessionTag(text: "Skipped", tint: .secondary)
                        }
                    }
                    .font(.headline)
                }
                Spacer(minLength: 0)
                Button(action: onList) {
                    Image(systemName: "list.bullet")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 50, height: 50)
                        .background(Theme.raised, in: Theme.controlShape)
                }
                .accessibilityLabel("Exercises")
            }

            SessionSetStrip(planned: session.setCount(for: slot), done: done, targets: advice.prefill.map(\.weight),
                            onEdit: onEditSet, onAdjust: onAdjustSets)

            SessionValueTile(
                label: done.count < setCount ? "REPS · SET \(done.count + 1) OF \(setCount)" : "REPS · EXTRA SET",
                value: "\(reps)", unit: "reps", detail: "Target \(slot.repRangeLabel)",
                onTap: { onEdit(.reps) },
                onUp: { reps += 1 },
                onDown: { reps = max(0, reps - 1) }
            )
            SessionValueTile(
                label: perSide ? "WEIGHT PER SIDE" : "WEIGHT",
                value: weight.weightString, unit: perSide ? "lb/side" : "lb", detail: lastTime,
                onTap: { onEdit(.weight) },
                onUp: { weight = steps.moved(weight, by: 1) },
                onDown: { weight = steps.moved(weight, by: -1) }
            )

            Label(nextLabel, systemImage: "arrow.turn.down.right")
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 40)
    }

    /// "Last: 135×10 · 135×9 · 135×8"
    private var lastTime: String? {
        guard let last = slot.lastSessionSets(excluding: session), !last.isEmpty else { return nil }
        return "Last: " + last.map { "\($0.weight.weightString)×\($0.reps.map(String.init) ?? "?")" }
            .joined(separator: " · ")
    }
}

/// One chip per set: logged sets in solid accent (tap to edit), the current set outlined, the
/// rest dim with their planned weight. − and + at the ends remove or add a set, for this workout only.
private struct SessionSetStrip: View {
    var planned: Int
    var done: [SetLog]
    var targets: [Double?]
    var onEdit: (SetLog) -> Void
    var onAdjust: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            adjustButton("minus", "Remove set", change: -1)
            ForEach(0..<max(planned, done.count, 1), id: \.self) { index in
                if done.indices.contains(index) {
                    let set = done[index]
                    Button { onEdit(set) } label: {
                        chip(top: set.weight.weightString, bottom: "×\(set.reps.map(String.init) ?? "-")")
                            .foregroundStyle(Theme.onAccent)
                            .background(Theme.accent, in: shape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Set \(index + 1), edit")
                } else if index == done.count {
                    chip(top: "SET \(index + 1)", bottom: "now")
                        .foregroundStyle(Theme.accent)
                        .background(Theme.accentFill, in: shape)
                        .overlay { shape.strokeBorder(Theme.accent, lineWidth: 2) }
                } else {
                    chip(top: "SET \(index + 1)", bottom: target(index).map { $0.weightString } ?? "–")
                        .foregroundStyle(.secondary)
                        .background(Theme.raised, in: shape)
                }
            }
            adjustButton("plus", "Add set", change: 1)
        }
        .frame(height: 56)
        .sensoryFeedback(.selection, trigger: planned)
    }

    private func adjustButton(_ symbol: String, _ label: String, change: Int) -> some View {
        let enabled = WorkoutLayout.allowedSets(done: done.count).contains(planned + change)
        return Button { onAdjust(change) } label: {
            Image(systemName: symbol)
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 40)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    private func target(_ index: Int) -> Double? {
        guard !targets.isEmpty else { return nil }
        return targets[min(index, targets.count - 1)]
    }

    private func chip(top: String, bottom: String) -> some View {
        VStack(spacing: 0) {
            Text(top).font(.system(size: 17, weight: .bold))
            Text(bottom).font(.system(size: 13, weight: .semibold))
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
    }
}

/// A tall tile for one value: label, a huge number (tap for the wheel) and big +/- buttons.
/// Grows to share the free height with its sibling.
private struct SessionValueTile: View {
    var label: String
    var value: String
    var unit: String
    var detail: String?
    var onTap: () -> Void
    var onUp: () -> Void
    var onDown: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(value)
                            .font(.system(size: 104, weight: .semibold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.35)
                        Text(unit.uppercased())
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Theme.accent)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if let detail {
                        Text(detail)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            VStack(spacing: 8) {
                step("plus", "Increase \(unit)", action: onUp)
                step("minus", "Decrease \(unit)", action: onDown)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
        .padding(12)
        .padding(.leading, 6)
        .frame(minHeight: 130, maxHeight: .infinity)
        .cardBackground()
        .sensoryFeedback(.selection, trigger: value)
    }

    private func step(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.accentFill, in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }
}

// MARK: - Rest

/// Rest filling the screen: a dial of ticks counting down, what's next, and +15s / Skip.
private struct SessionRestPanel: View {
    var nextSlot: PlanSlot?
    var session: WorkoutSession
    var nextWeight: Double
    var nextReps: Int
    var onExtend: () -> Void
    var onSkip: () -> Void
    @Environment(RestTimer.self) private var restTimer

    private static let ticks = StrokeStyle(lineWidth: 18, dash: [3, 6])

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Recovery")
                    .font(.system(size: 34, weight: .bold))
                Spacer()
                if restTimer.isWorkoutPaused {
                    SessionTag(text: "Paused", tint: Theme.timer, symbol: "pause.fill")
                }
            }

            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                ZStack {
                    Circle()
                        .stroke(Theme.raised, style: Self.ticks)
                    Circle()
                        .trim(from: 0, to: 1 - progress(at: context.date))
                        .stroke(Theme.timer, style: Self.ticks)
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 2) {
                        Text(restTimer.remaining(at: context.date).clockString)
                            .font(.system(size: 88, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                        Text("of \(restTimer.targetSeconds.clockString)")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(restTimer.isWorkoutPaused ? Theme.timer.opacity(0.45) : Theme.timer)
                    .padding(36)
                }
                .padding(9)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("UP NEXT")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(nextSlot?.displayName ?? "Finish")
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let nextSlot {
                    Text(nextDetail(nextSlot))
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardBackground()

            HStack(spacing: 12) {
                restButton("+15s", action: onExtend)
                restButton("Skip", action: onSkip)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 40)
    }

    /// 0...1 of the rest gone by, frozen while paused.
    private func progress(at date: Date) -> Double {
        guard let start = restTimer.startedAt, restTimer.targetSeconds > 0 else { return 1 }
        let now = restTimer.workoutPausedAt.map { min($0, date) } ?? date
        return min(1, max(0, now.timeIntervalSince(start) / Double(restTimer.targetSeconds)))
    }

    /// "Set 3 of 4 · 135 lb × 10"
    private func nextDetail(_ slot: PlanSlot) -> String {
        let done = session.sets(for: slot).count
        let unit = slot.exercise?.perSide == true ? "lb/side" : "lb"
        let count = session.setCount(for: slot)
        let set = done < count ? "Set \(done + 1) of \(count)" : "Extra set"
        return "\(set) · \(nextWeight.weightString) \(unit) × \(nextReps)"
    }

    private func restButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .background(Theme.accentFill, in: Theme.controlShape)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Set log page

private struct SessionSetLogPage: View {
    var slot: PlanSlot?
    var session: WorkoutSession
    var onEdit: (SetLog) -> Void

    var body: some View {
        if let slot {
            let done = session.sets(for: slot)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(slot.displayName)
                        .font(.title2.weight(.bold))
                        .padding(.bottom, 4)

                    if done.isEmpty {
                        Text("No sets yet")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .cardBackground()
                    }
                    ForEach(done) { set in
                        Button { onEdit(set) } label: {
                            HStack {
                                Text("\(set.setNumber)")
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, alignment: .leading)
                                ValueUnit(value: set.weight.weightString, unit: "lb", size: 24, tint: .white)
                                Text("×").foregroundStyle(.secondary)
                                ValueUnit(value: set.reps.map(String.init) ?? "-", unit: "reps", size: 24, tint: .white)
                                Spacer()
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Theme.accent)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 60)
                            .cardBackground()
                        }
                        .buttonStyle(.plain)
                    }

                    if let last = slot.lastSessionSets(excluding: session), !last.isEmpty {
                        Text("LAST TIME")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                        Text(last.map { "\($0.weight.weightString)×\($0.reps.map(String.init) ?? "?")" }
                            .joined(separator: "   "))
                            .font(.title3.monospacedDigit())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 48)
            }
        } else {
            Color.clear
        }
    }
}

// MARK: - Shared pieces

struct SessionTag: View {
    var text: String
    var tint: Color
    var symbol: String?

    var body: some View {
        HStack(spacing: 2) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.18), in: Theme.tagShape)
    }
}

enum SessionEquipment {
    static func name(_ equipment: Equipment) -> String {
        switch equipment {
        case .machine: "Machine"
        default: equipment.label
        }
    }
}

private struct SessionWheelEntrySheet: View {
    var unit: String
    var values: [Double]
    @Binding var value: Double
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Picker(unit, selection: $value) {
                ForEach(values, id: \.self) { v in
                    Text("\(v.weightString) \(unit)").tag(v)
                }
            }
            .pickerStyle(.wheel)
            .navigationTitle(unit.capitalized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Edit set

struct EditSetSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var set: SetLog
    @State private var weight: Double = 0
    @State private var reps: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $weight, in: (set.slot?.exercise?.baseWeight ?? 0)...2000,
                            step: max(set.slot?.exercise?.increment ?? 5, 0.5)) {
                        LabeledContent("Weight", value: "\(weight.weightString) lb")
                    }
                    Stepper(value: $reps, in: 0...100) {
                        LabeledContent("Reps", value: "\(reps)")
                    }
                }
                .listRowBackground(Theme.card)
                Section {
                    Button("Delete Set", role: .destructive) {
                        context.deleteAndRenumber(set)
                        try? context.save()
                        dismiss()
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle("Set \(set.setNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        set.weight = weight
                        set.reps = reps
                        set.touch()
                        set.session?.touch()
                        try? context.save()
                        dismiss()
                    }
                }
            }
            .onAppear {
                weight = set.weight
                reps = set.reps ?? 0
            }
        }
    }
}

extension PlanSlot {
    /// Sets from the latest earlier session that logged this slot.
    func lastSessionSets(excluding session: WorkoutSession) -> [SetLog]? {
        let earlier = logs.filter { $0.session != nil && $0.session?.id != session.id }
        guard let latest = earlier.max(by: { $0.completedAt < $1.completedAt })?.session else { return nil }
        return latest.sets(for: self)
    }
}
