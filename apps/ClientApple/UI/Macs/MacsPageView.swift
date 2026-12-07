import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct MacsPageView: View {
    let store: WorkspaceStore
    let onOpenPairing: () -> Void
    let onOpenGroupManager: () -> Void
    let onOpenConnectionCheck: (PairedHostRecord) -> Void
    let onOpenCloudflareAuth: (String) -> Void
    let onOpenUpgrade: (UpgradePromptReason) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    @State private var selectedHostForDetails: PairedHostRecord?

    var body: some View {
        KitScrollPage {
            KitSection(header: "Paired Macs") {
                if store.pairedHosts.isEmpty {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .gray),
                        title: "No Paired Macs",
                        subtitle: "Pair a Mac on your local network using a QR code or manual details."
                    )
                } else {
                    ForEach(store.pairedHosts) { host in
                        macRow(host)
                    }
                }
            }

            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "plus", tint: .blue),
                    title: "Add Mac",
                    action: onOpenPairing
                )
                KitRow(
                    glyph: KitRowGlyph(systemImage: "square.stack.3d.up.fill", tint: .indigo),
                    title: "Device Groups",
                    action: openDeviceGroups,
                    trailing: {
                        HStack(spacing: 8) {
                            Text("\(store.deviceGroups.count)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.textBadge.color)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(palette.badge.color, in: .capsule)
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.textSecondary.color)
                                .accessibilityHidden(true)
                        }
                    }
                )
            }
        }
        .sheet(item: $selectedHostForDetails) { host in
            MacDetailsSheetView(
                store: store,
                host: host,
                onOpenConnectionCheck: { onOpenConnectionCheck(host) },
                onOpenCloudflareAuth: onOpenCloudflareAuth,
                onOpenUpgrade: onOpenUpgrade,
                onOpenTailnetSignIn: onOpenTailnetSignIn
            )
        }
    }

    private func macRow(_ host: PairedHostRecord) -> some View {
        let reach = store.tailnetReach(for: host)
        let kind = MacDeviceKind.resolve(for: host)
        let address = host.tailnetRoute?.magicDNSName ?? host.endpoints.first ?? "Local Network"
        let statusWord = TailnetReachSummary(reach: reach, hostName: host.hostName).word
        let isReadOnly = store.accessLevel(for: host) == .readOnlyDueToTierLimit

        return KitRow(
            glyph: KitRowGlyph(systemImage: kind.systemImage, tint: .blue),
            title: host.hostName,
            subtitle: address,
            action: { Task { try? await store.connect(to: host) } },
            trailing: {
                HStack(spacing: 10) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(statusWord)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .lineLimit(1)
                        if isReadOnly {
                            Text("Read-Only")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(KitTint.orange.color)
                        }
                    }
                    Button {
                        selectedHostForDetails = host
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.title3)
                            .foregroundStyle(palette.textAction.color)
                            .frame(width: 32, height: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Details for \(host.hostName)")
                }
            }
        )
    }

    private func openDeviceGroups() {
        if store.entitlementSnapshot.canManageDeviceGroups {
            onOpenGroupManager()
        } else {
            onOpenUpgrade(.deviceGroups)
        }
    }
}
