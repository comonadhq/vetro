import SwiftUI

private let palette = KitPalette.standard

struct FailoverStatusBannerView: View {
    let store: WorkspaceStore

    var body: some View {
        if store.failoverStatus.isVisibleBanner {
            HStack(spacing: 10) {
                statusIcon
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.failoverStatus.titleText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.textPrimary.color)
                        .lineLimit(2)
                    Text(store.failoverStatus.detailText)
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary.color)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(store.failoverStatus.isReconnecting ? "Cancel" : "Dismiss") {
                    store.cancelFailover()
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .accessibilityIdentifier("vetro.failoverBanner.cancel")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .accessibilityIdentifier("vetro.failoverBanner")
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch store.failoverStatus {
        case .idle:
            EmptyView()
        case .reconnecting, .reconnectingAfterHostUpdate:
            ProgressView()
                .controlSize(.small)
        case .waitingForNetwork:
            Image(systemName: "wifi.slash")
                .foregroundStyle(KitTint.orange.color)
        case .exhausted:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(KitTint.orange.color)
        }
    }
}
