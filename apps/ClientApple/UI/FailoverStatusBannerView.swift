import SwiftUI

struct FailoverStatusBannerView: View {
    let store: WorkspaceStore

    var body: some View {
        if store.failoverStatus.isVisibleBanner {
            HStack(spacing: 10) {
                statusIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.failoverStatus.titleText)
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                    Text(store.failoverStatus.detailText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(store.failoverStatus.isReconnecting ? "Cancel" : "Dismiss") {
                    store.cancelFailover()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("vetro.failoverBanner.cancel")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .accessibilityIdentifier("vetro.failoverBanner")
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch store.failoverStatus {
        case .idle:
            EmptyView()
        case .reconnecting:
            ProgressView()
                .controlSize(.small)
        case .waitingForNetwork:
            Image(systemName: "wifi.slash")
                .foregroundStyle(.orange)
        case .exhausted:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}
