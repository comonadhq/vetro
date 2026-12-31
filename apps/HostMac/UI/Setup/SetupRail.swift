import SwiftUI

private let palette = KitPalette.standard

struct SetupRail: View {
    let facts: HostSetupFacts
    let pairedPhone: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VetroMark()
                .frame(width: 34, height: 25)
                .padding(.bottom, 6)
            Text("Set Up Vetro")
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 10)
            ForEach(HostSetupStep.allCases) { step in
                let state = hostSetupStepState(step, for: facts)
                SetupRailRow(step: step, state: state, title: title(of: step, state: state))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: facts)
    }

    private func title(of step: HostSetupStep, state: HostSetupStepState) -> String {
        guard step == .scan, state == .done, let pairedPhone else {
            return step.title
        }
        return "\(pairedPhone) is paired"
    }
}

private struct SetupRailRow: View {
    let step: HostSetupStep
    let state: HostSetupStepState
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            badge
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .fontWeight(state == .now ? .semibold : .regular)
                    .foregroundStyle(state == .now ? palette.textPrimary.color : palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if state == .skipped {
                    Text("Skipped")
                        .font(.caption)
                        .foregroundStyle(palette.textCaution.color)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue) of \(HostSetupStep.allCases.count), \(title)")
        .accessibilityValue(state.word)
        .accessibilityAddTraits(state == .now ? .isSelected : [])
    }

    @ViewBuilder private var badge: some View {
        switch state {
        case .later:
            number(palette.textSecondary.color, on: palette.control.color)
        case .now:
            number(.white, on: KitTint.blue.color)
        case .done:
            Image(systemName: "checkmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KitTint.green.color, in: .circle)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        case .skipped:
            Image(systemName: "minus")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KitTint.caution.color, in: .circle)
        }
    }

    private func number(_ ink: Color, on fill: Color) -> some View {
        Text("\(step.rawValue)")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: .circle)
    }
}

private extension HostSetupStepState {
    var word: String {
        switch self {
        case .later: "Later"
        case .now: "Now"
        case .done: "Done"
        case .skipped: "Skipped"
        }
    }
}
