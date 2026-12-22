import BeockKit
import SwiftUI

/// Every exercise in the workout, like the list on the phone: target, weight and the sets done so
/// far. Tap one to jump to it, − and + change its sets, and hold and drag (or swipe) to move it.
/// Changes are for this workout only.
struct WatchExerciseListSheet: View {
    var model: WatchSessionModel
    var onJump: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.slots) { slot in
                    let isFocused = slot.id == model.focusedSlot?.id
                    ExerciseRow(model: model, slot: slot, isFocused: isFocused) { jump(to: slot) }
                        .listItemTint(isFocused ? WatchTheme.voltFill : nil)
                        .swipeActions(edge: .leading) {
                            Button("Move Up", systemImage: "arrow.up") { move(slot, by: -1) }
                                .tint(.blue)
                                .disabled(slot.id == model.slots.first?.id)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Move Down", systemImage: "arrow.down") { move(slot, by: 1) }
                                .tint(.blue)
                                .disabled(slot.id == model.slots.last?.id)
                        }
                }
                .onMove { model.moveExercises(from: $0, to: $1) }
            }
            .navigationTitle("Exercises")
        }
    }

    private func jump(to slot: WatchSlot) {
        guard let index = model.slots.firstIndex(where: { $0.id == slot.id }) else { return }
        onJump(index)
        dismiss()
    }

    private func move(_ slot: WatchSlot, by change: Int) {
        guard let index = model.slots.firstIndex(where: { $0.id == slot.id }),
              model.slots.indices.contains(index + change) else { return }
        withAnimation {
            // The destination is counted before the row is taken out.
            model.moveExercises(from: [index], to: change > 0 ? index + change + 1 : index + change)
        }
    }
}

private struct ExerciseRow: View {
    var model: WatchSessionModel
    var slot: WatchSlot
    var isFocused: Bool
    var onJump: () -> Void

    private var done: Int { model.sets(for: slot).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Plain buttons, so each part of the row takes its own taps.
            Button(action: onJump) { title }
                .buttonStyle(.plain)
            HStack(spacing: 4) {
                setButton("minus", "Remove set", change: -1)
                setDots
                    .frame(maxWidth: .infinity)
                setButton("plus", "Add set", change: 1)
            }
        }
        .padding(.vertical, 4)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if let group = slot.supersetGroup {
                    Text(group)
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(.purple)
                        .background(Color.purple.opacity(0.25), in: .capsule)
                }
                Text(slot.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isFocused ? WatchTheme.volt : .primary)
                    .lineLimit(2)
            }
            Text(detail)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// A dot per set, or "2/9" when there are too many to fit between the buttons.
    private var setDots: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 3) {
                ForEach(0..<max(slot.sets, done), id: \.self) { index in
                    Image(systemName: index < done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index < done ? WatchTheme.volt : Color.secondary)
                }
            }
            Text("\(done)/\(slot.sets)")
                .monospacedDigit()
        }
        .font(.system(size: 13))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(slot.sets) sets done")
    }

    private func setButton(_ symbol: String, _ label: String, change: Int) -> some View {
        let enabled = model.canAdjustSets(of: slot, by: change)
        return Button { model.adjustSets(of: slot, by: change) } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(WatchTheme.volt)
                .frame(width: 36, height: 32)
                .background(WatchTheme.volt.opacity(0.25), in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private var detail: String {
        guard let weight = model.plannedWeight(for: slot) else { return slot.targetLabel }
        return "\(slot.targetLabel) · \(weight.watchWeight) lb"
    }
}
