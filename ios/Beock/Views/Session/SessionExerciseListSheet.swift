import BeockKit
import SwiftUI

/// Every exercise in the session as a compact row. Tap to jump, swipe to skip, − and + to change
/// its sets, hold and drag to reorder. Order and set changes are for this workout only.
struct SessionExerciseListSheet: View {
    var slots: [PlanSlot]
    var session: WorkoutSession
    var focusedSlotID: UUID?
    var skipped: Set<UUID>
    var weightFor: (PlanSlot) -> Double?
    var onJump: (PlanSlot) -> Void
    var onToggleSkip: (PlanSlot) -> Void
    var onAdjustSets: (PlanSlot, Int) -> Void
    var onMove: (IndexSet, Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(slots) { slot in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            onJump(slot)
                            dismiss()
                        } label: {
                            row(slot)
                        }
                        setControls(slot)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(slot.id == focusedSlotID ? Theme.voltFill : Theme.card)
                    .swipeActions {
                        let isSkipped = skipped.contains(slot.id)
                        Button(isSkipped ? "Unskip" : "Skip") { onToggleSkip(slot) }
                            .tint(isSkipped ? .gray : .orange)
                    }
                }
                .onMove(perform: onMove)
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ slot: PlanSlot) -> some View {
        let done = session.sets(for: slot).count
        let isSkipped = skipped.contains(slot.id)
        let complete = done >= session.setCount(for: slot)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let group = slot.supersetGroup {
                        SessionTag(text: group, tint: .purple)
                    }
                    Text(slot.displayName)
                        .font(.headline)
                        .foregroundStyle(slot.id == focusedSlotID ? Theme.volt : .primary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("\(session.setCount(for: slot)) × \(slot.repRangeLabel)\(slot.exercise?.perSide == true ? " /side" : "")")
                    if let weight = weightFor(slot) {
                        Text("·")
                        Text("\(weight.weightString) lb")
                    }
                    if isSkipped {
                        Text("· Skipped")
                    }
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .opacity(isSkipped && !complete ? 0.5 : 1)
    }

    /// − and + around a dot per set.
    private func setControls(_ slot: PlanSlot) -> some View {
        let done = session.sets(for: slot).count
        let count = session.setCount(for: slot)
        return HStack(spacing: 12) {
            setButton("minus", "Remove set", slot: slot, change: -1)
            HStack(spacing: 3) {
                ForEach(0..<max(count, done), id: \.self) { index in
                    Image(systemName: index < done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index < done ? Theme.volt : Color.secondary)
                }
            }
            .font(.subheadline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(done) of \(count) sets done")
            setButton("plus", "Add set", slot: slot, change: 1)
        }
    }

    private func setButton(_ symbol: String, _ label: String, slot: PlanSlot, change: Int) -> some View {
        let allowed = WorkoutLayout.allowedSets(done: session.sets(for: slot).count)
        let enabled = allowed.contains(session.setCount(for: slot) + change)
        return Button { onAdjustSets(slot, change) } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.volt)
                .frame(width: 44, height: 36)
                .background(Theme.volt.opacity(0.16), in: .capsule)
                .contentShape(.rect)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}
