import SwiftUI

struct PlanSettingsView: View {
    let store: WorkspaceStore
    let onOpenUpgrade: (UpgradePromptReason) -> Void
    @State private var isRestoring = false
    @State private var restoreMessage: LocalizedStringResource?

    var body: some View {
        KitScrollPage {
            KitSection(
                header: "Current Plan",
                footer: PersonalUpgradeCopy.readOnlyNote
            ) {
                currentPlanRow
                KitValueRow(
                    title: "Paired Macs",
                    value: store.entitlementSnapshot.hasUnlimitedHosts ? "Unlimited" : "1 included"
                )
                KitValueRow(
                    title: "Device Groups",
                    value: store.entitlementSnapshot.canManageDeviceGroups ? "Included" : "Vetro Personal"
                )
                KitValueRow(
                    title: "Cloudflare Tunnel",
                    value: store.entitlementSnapshot.hasUnlimitedHosts ? "Included" : "Vetro Personal"
                )
            }

            if store.entitlementSnapshot.hasPendingPurchase {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange),
                        title: PersonalUpgradeCopy.pendingLabel
                    )
                }
            }

            if let restoreMessage {
                KitCard {
                    KitRow(title: restoreMessage)
                }
            }

            if store.entitlementSnapshot.mode.requiresSubscriptionCheck {
                VStack(spacing: 12) {
                    if !store.entitlementSnapshot.hasUnlimitedHosts {
                        KitPrimaryButton(title: "Upgrade to Vetro Personal") {
                            onOpenUpgrade(.manual)
                        }
                    }
                    KitCard {
                        KitActionRow(title: PersonalUpgradeCopy.restoreLabel) {
                            restorePurchases()
                        }
                        .disabled(isRestoring)
                    }
                }
            }

            KitSection(header: ClientLegalLinks.sectionTitle) {
                ForEach(ClientLegalLinks.planSettingsLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }
        }
    }

    @ViewBuilder
    private var currentPlanRow: some View {
        if let localizedTier = store.entitlementSnapshot.tier.localizedDisplayName, let localizedSubtitle {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
                title: localizedTier,
                subtitle: localizedSubtitle
            )
        } else {
            #if VETRO_DISABLE_BILLING
                KitRow(
                    glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
                    verbatimTitle: store.entitlementSnapshot.tier.displayName,
                    verbatimSubtitle: "Self-built binary with billing disabled."
                )
            #endif
        }
    }

    private var localizedSubtitle: LocalizedStringResource? {
        switch store.entitlementSnapshot.tier {
        case .free:
            "1 Mac on the local network or Tailscale."
        case .personalYearly, .personalLifetime:
            "Unlimited Macs, Device Groups, and Cloudflare Tunnel."
        case .selfBuilt:
            nil
        }
    }

    private func restorePurchases() {
        guard !isRestoring else {
            return
        }
        isRestoring = true
        restoreMessage = nil
        Task {
            defer { isRestoring = false }
            await store.restorePurchases()
            if store.entitlementSnapshot.hasUnlimitedHosts {
                restoreMessage = "Vetro Personal is active."
            } else {
                restoreMessage = "No active Vetro Personal purchase was found."
            }
        }
    }
}
