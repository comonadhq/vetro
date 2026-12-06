import SwiftUI
import TransportCore

private let palette = KitPalette.standard

enum WorkspaceAccessBadge: Sendable {
    case viewOnly
    case readOnly
}

struct WorkspaceStatusPill: View {
    let hostName: String
    let route: TransportRoute?
    let badge: WorkspaceAccessBadge?
    let height: CGFloat
    let onReadOnlyTap: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(KitTint.green.color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(hostName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            if let routeName {
                Text(routeName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textSecondary.color)
            }
            badgeView
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 14)
        .frame(height: height)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.statusPill")
    }

    private var routeName: String? {
        switch route {
        case .localNetwork: "Local Network"
        case .tailnet: "Tailscale"
        case .cloudflareNamedTunnel: "Cloudflare"
        case .cloudflareQuickTunnel: "Quick Tunnel"
        case nil: nil
        }
    }

    @ViewBuilder
    private var badgeView: some View {
        switch badge {
        case .readOnly:
            Button(action: onReadOnlyTap) {
                badgeLabel("Read-Only", systemImage: "lock.fill")
            }
            .buttonStyle(.plain)
        case .viewOnly:
            badgeLabel("View-Only", systemImage: "eye.fill")
        case nil:
            EmptyView()
        }
    }

    private func badgeLabel(_ title: String, systemImage: String) -> some View {
        Label {
            Text(title)
                .foregroundStyle(palette.textBadge.color)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(KitTint.orange.color)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(palette.badge.color, in: .capsule)
    }
}
