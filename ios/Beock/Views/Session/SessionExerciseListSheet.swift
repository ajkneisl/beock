import BeockKit
import SwiftUI

/// Every exercise in the session as a compact row. Tap to jump, swipe to skip, hold and drag
/// to reorder (this workout only). Sets are added and removed on the exercise screen.
struct SessionExerciseListSheet: View {
    var slots: [PlanSlot]
    var session: WorkoutSession
    var focusedSlotID: UUID?
    var skipped: Set<UUID>
    var weightFor: (PlanSlot) -> Double?
    var onJump: (PlanSlot) -> Void
    var onToggleSkip: (PlanSlot) -> Void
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
                        setDots(slot)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(slot.id == focusedSlotID ? Theme.accentFill : Theme.card)
                    .swipeActions {
                        let isSkipped = skipped.contains(slot.id)
                        Button(isSkipped ? "Unskip" : "Skip") { onToggleSkip(slot) }
                            .tint(isSkipped ? .gray : Theme.caution)
                    }
                }
                .onMove(perform: onMove)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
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
                        SessionTag(text: group, tint: Theme.violet)
                    }
                    Text(slot.displayName)
                        .font(.headline)
                        .foregroundStyle(slot.id == focusedSlotID ? Theme.accent : .primary)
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

    /// A dot per set, filled once it is logged.
    private func setDots(_ slot: PlanSlot) -> some View {
        let done = session.sets(for: slot).count
        let count = session.setCount(for: slot)
        return HStack(spacing: 3) {
            ForEach(0..<max(count, done), id: \.self) { index in
                Image(systemName: index < done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(index < done ? Theme.accent : Color.secondary)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(count) sets done")
    }
}
