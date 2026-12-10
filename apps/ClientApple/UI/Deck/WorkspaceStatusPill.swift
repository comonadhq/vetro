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
    var onTap: (() -> Void)?
    let onReadOnlyTap: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            pillContent(showRoute: true, compactBadge: false, horizontalPadding: 12)
            pillContent(showRoute: false, compactBadge: false, horizontalPadding: 10)
            pillContent(showRoute: false, compactBadge: true, horizontalPadding: 8)
        }
        .frame(height: height)
        .glassEffect(
            onTap != nil
                ? .regular.tint(palette.barButton.color).interactive()
                : .regular.tint(palette.barButton.color),
            in: .capsule
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.statusPill")
    }

    private func pillContent(showRoute: Bool, compactBadge: Bool, horizontalPadding: CGFloat) -> some View {
        HStack(spacing: compactBadge ? 4 : 6) {
            statusButton(showRoute: showRoute, compactBadge: compactBadge)
            if badge == .readOnly {
                Button(action: onReadOnlyTap) {
                    badgeLabel("Read-Only", systemImage: "lock.fill", compact: compactBadge)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Read-Only")
                .accessibilityHint("Opens Vetro Personal upgrade options")
                .accessibilityIdentifier("workspace.readOnlyBadgeButton")
            }
        }
        .padding(.horizontal, horizontalPadding)
    }

    @ViewBuilder
    private func statusButton(showRoute: Bool, compactBadge: Bool) -> some View {
        if let onTap {
            Button(action: onTap) {
                statusLabel(showRoute: showRoute, compactBadge: compactBadge)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(primaryAccessibilityLabel)
            .accessibilityHint("Opens Connection Check")
            .accessibilityIdentifier("workspace.statusPillButton")
        } else {
            statusLabel(showRoute: showRoute, compactBadge: compactBadge)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(primaryAccessibilityLabel)
                .accessibilityIdentifier("workspace.statusPillButton")
        }
    }

    private func statusLabel(showRoute: Bool, compactBadge: Bool) -> some View {
        HStack(spacing: compactBadge ? 4 : 6) {
            Circle()
                .fill(KitTint.green.color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(verbatim: hostName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            if showRoute, let routeName {
                Text(routeName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(0)
            }
            if badge == .viewOnly {
                badgeLabel("View-Only", systemImage: "eye.fill", compact: compactBadge)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .minimumScaleFactor(0.8)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var primaryAccessibilityLabel: String {
        var parts = [hostName]
        if let routeName {
            parts.append(String(localized: routeName))
        }
        if badge == .viewOnly {
            parts.append(String(localized: "View-Only"))
        }
        return parts.joined(separator: ", ")
    }

    private var routeName: LocalizedStringResource? {
        switch route {
        case .localNetwork: "Local Network"
        case .tailnet: "Tailscale"
        case .cloudflareNamedTunnel: "Cloudflare"
        case .cloudflareQuickTunnel: "Quick Tunnel"
        case nil: nil
        }
    }

    @ViewBuilder
    private func badgeLabel(_ title: LocalizedStringResource, systemImage: String, compact: Bool) -> some View {
        if compact {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(KitTint.orange.color)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(palette.badge.color, in: .capsule)
                .accessibilityHidden(true)
        } else {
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
}
