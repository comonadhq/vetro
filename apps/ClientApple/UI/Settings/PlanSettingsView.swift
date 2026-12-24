import SwiftUI

struct PlanSettingsView: View {
    let store: WorkspaceStore
    let onOpenPlanPage: () -> Void
    @State private var isRestoring = false
    @State private var restoreMessage: LocalizedStringResource?

    var body: some View {
        KitScrollPage {
            KitSection(
                header: "Current Plan",
                footer: PersonalUpgradeCopy.readOnlyNote
            ) {
                currentPlanRow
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
                    if store.planAccess == .needsPlan {
                        KitPrimaryButton(title: "See Prices", action: onOpenPlanPage)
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
        if store.entitlementSnapshot.mode.requiresSubscriptionCheck {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
                title: store.entitlementSnapshot.plan.title,
                subtitle: store.entitlementSnapshot.plan.line
            )
        } else {
            #if VETRO_DISABLE_BILLING
                KitRow(
                    glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
                    verbatimTitle: "Self-Built",
                    verbatimSubtitle: "Self-built binary with billing disabled."
                )
            #endif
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
            if store.planAccess == .open {
                restoreMessage = "Vetro Personal is active."
            } else {
                restoreMessage = "No active Vetro Personal purchase was found."
            }
        }
    }
}
