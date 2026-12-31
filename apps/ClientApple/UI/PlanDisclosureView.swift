import SwiftUI

struct PlanDisclosureView: View {
    let summary: LocalizedStringResource

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(summary)
                .font(.footnote)
                .foregroundStyle(KitPalette.standard.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            if let cancelURL = PlanDisclosureCopy.cancelURL {
                Link(destination: cancelURL) {
                    Text("See how to cancel")
                }
                .font(.footnote)
            }
            if let refundURL = PlanDisclosureCopy.refundURL {
                Link(destination: refundURL) {
                    Text("Request a refund from Apple")
                }
                .font(.footnote)
            }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("upgrade.planDisclosure")
    }
}
