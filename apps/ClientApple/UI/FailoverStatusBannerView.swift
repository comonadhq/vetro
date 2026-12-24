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
                KitBannerButton(title: "Cancel", tint: palette.textAction.color) { store.stopReconnecting() }
                    .accessibilityIdentifier("vetro.failoverBanner.cancel")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("vetro.failoverBanner")
            .kitSpeaking(spokenSentences)
        }
    }

    private var spokenSentences: [LocalizedStringResource] {
        guard case .waitingForNetwork = store.failoverStatus else {
            return []
        }
        return [store.failoverStatus.titleText, store.failoverStatus.detailText]
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch store.failoverStatus {
        case .idle, .exhausted:
            EmptyView()
        case .reconnecting, .reconnectingAfterHostUpdate:
            ProgressView()
                .controlSize(.small)
        case .waitingForNetwork:
            Image(systemName: "wifi.slash")
                .foregroundStyle(KitTint.orange.color)
        }
    }
}
