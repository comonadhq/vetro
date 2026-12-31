import SwiftUI

private let palette = KitPalette.standard

struct SetupRail: View {
    let facts: HostSetupFacts
    let pairedPhone: String?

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
        .kitAnimation(.quick, value: facts)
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if state == .skipped {
                Image(systemName: "minus")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textCaution.color)
                    .frame(width: 22, alignment: .leading)
            } else {
                KitStepIndex(place: place, state: state.kit)
            }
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

    private var place: KitStepPlace {
        KitStepPlace(number: step.rawValue, count: HostSetupStep.allCases.count)
    }
}

private extension HostSetupStepState {
    var kit: KitStepState {
        switch self {
        case .later, .skipped: .next
        case .now: .now
        case .done: .done
        }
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
