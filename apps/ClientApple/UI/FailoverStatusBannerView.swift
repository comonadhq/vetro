import SwiftUI

private let palette = KitPalette.standard

struct FailoverStatusBannerView: View {
    let store: WorkspaceStore

    var body: some View {
        if store.failoverStatus.isVisibleBanner {
            KitBanner {
                statusIcon
                    .frame(width: 22)
            } message: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.failoverStatus.titleText)
                        .fontWeight(.semibold)
                    Text(store.failoverStatus.detailText)
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary.color)
                }
            } actions: {
                KitBannerButton(
                    title: store.failoverStatus.isReconnecting ? "Cancel" : "Dismiss",
                    tint: palette.textAction.color
                ) { store.cancelFailover() }
                    .accessibilityIdentifier("vetro.failoverBanner.cancel")
            }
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
