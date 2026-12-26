import BeockKit
import SwiftUI
import WatchKit

/// "How hard was it?" after Finish, like the Workout app: turn the Crown or tap +/- for 1 to 10,
/// then Save, or Skip. Saved to Health with the workout.
struct EffortView: View {
    /// The rating, or nil when skipped.
    var onDone: (Int?) -> Void

    @State private var crown: Double = 5
    private var score: Int { Int(crown.rounded()) }

    var body: some View {
        VStack(spacing: 6) {
            Text("Effort")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                step("minus") { crown = max(1, crown.rounded() - 1) }
                VStack(spacing: 0) {
                    Text("\(score)")
                        .font(.system(size: 44, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(WorkoutEffort.label(score))
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(tint)
                .frame(minWidth: 70)
                step("plus") { crown = min(10, crown.rounded() + 1) }
            }
            .focusable()
            .digitalCrownRotation($crown, from: 1, through: 10, by: 1, sensitivity: .low,
                                  isContinuous: false, isHapticFeedbackEnabled: true)

            ProgressView(value: Double(score), total: 10)
                .tint(tint)

            Button("Save") {
                WKInterfaceDevice.current().play(.success)
                onDone(score)
            }
            .buttonStyle(AccentButtonStyle())
            .doubleTapAction()
            Button("Skip") { onDone(nil) }
                .font(.system(size: 15))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .animation(.snappy, value: score)
    }

    private var tint: Color {
        switch score {
        case ...3: WatchTheme.positive
        case 4...6: WatchTheme.accent
        case 7...8: WatchTheme.caution
        default: .red
        }
    }

    private func step(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 34, height: 34)
                .background(WatchTheme.accentFill, in: WatchTheme.controlShape)
                .foregroundStyle(WatchTheme.accent)
        }
        .buttonStyle(.plain)
    }
}
