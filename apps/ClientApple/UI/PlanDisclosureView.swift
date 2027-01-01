import SwiftUI

struct PlanDisclosureView: View {
    let sentences: [LocalizedStringResource]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(sentences.enumerated()), id: \.offset) { _, sentence in
                Text(sentence)
                    .foregroundStyle(KitPalette.standard.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            link("See how to cancel", to: PlanDisclosureCopy.cancelURL)
            link("Request a refund from Apple", to: PlanDisclosureCopy.refundURL)
        }
        .font(.footnote)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("upgrade.planDisclosure")
    }

    @ViewBuilder
    private func link(_ title: LocalizedStringResource, to url: URL?) -> some View {
        if let url {
            Link(destination: url) {
                Text(title)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
        }
    }
}
