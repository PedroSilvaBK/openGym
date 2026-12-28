import SwiftUI

/*
 * "How many reps?", after the Done of a set whose motion is recorded: the answer key a rep counter
 * is checked against (ml/README.md). Nothing is filled in, not even the target: a number on show
 * gets accepted, and then says nothing about what was lifted. The rest runs on behind it.
 */
struct RepCountView: View {
    @EnvironmentObject var store: SessionStore
    @FocusState private var focused: Bool
    @State private var turned = 0           // the crown: 0 is no answer yet
    @State private var typing = false
    @Environment(\.accent) private var accent

    private static let most = 200

    var body: some View {
        VStack(spacing: 4) {
            Text("How many reps?")
                .font(.system(.headline, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
            if let name = store.countFor?.end["exercise"] as? String {
                Text(verbatim: name)
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(verbatim: turned > 0 ? "\(turned)" : "–")
                .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(turned > 0 ? accent : Theme.label2)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .digitalCrownRotation(detent: $turned, from: 0, through: RepCountView.most, by: 1,
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                .onTapGesture { typing = true }
                .accessibilityElement()
                .accessibilityLabel(Text("Reps"))
                .accessibilityValue(turned > 0 ? Text(verbatim: "\(turned)") : Text("None"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("repCount")
                .accessibilityAction { typing = true }
                .accessibilityAdjustableAction { turned = min(RepCountView.most, max(0, turned + ($0 == .increment ? 1 : -1))) }
            HStack(spacing: 4) {
                Button { store.answerCount(nil) } label: { Text("Skip").lineLimit(1).minimumScaleFactor(0.6) }
                    .buttonStyle(RowButtonStyle())
                Button { store.answerCount(Double(turned)) } label: { Text("Save") }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(turned == 0)
                    .pressedByDoubleTap()
            }
        }
        .padding(.horizontal, 2)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .onAppear { focused = true }
        .fullScreenCover(isPresented: $typing, onDismiss: { focused = true }) {
            KeypadView(field: .reps, unit: "", start: Double(turned)) { turned = Int($0) }
        }
    }
}
