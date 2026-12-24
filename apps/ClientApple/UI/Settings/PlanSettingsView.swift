import SwiftUI

struct PlanSettingsView: View {
    let store: WorkspaceStore
    let onOpenPlanPage: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @State private var isBusy = false
    @State private var message: LocalizedStringResource?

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

            if let message {
                KitCard {
                    KitRow(title: message)
                }
            }

            if store.entitlementSnapshot.mode.requiresSubscriptionCheck {
                VStack(spacing: 12) {
                    mainAction
                    KitCard {
                        subscriptionActions
                        KitActionRow(title: PersonalUpgradeCopy.restoreLabel) {
                            run(restore)
                        }
                    }
                    .disabled(isBusy)
                }
            }

            KitSection(header: ClientLegalLinks.sectionTitle) {
                ForEach(ClientLegalLinks.planSettingsLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }
        }
        .task {
            await store.followSubscription()
        }
        .kitAnnouncing(message)
    }

    @ViewBuilder
    private var mainAction: some View {
        switch store.planDetails {
        case .none, .ended:
            KitPrimaryButton(title: PersonalUpgradeCopy.seePricesLabel, action: onOpenPlanPage)
        case .paymentFailed:
            KitPrimaryButton(title: PersonalUpgradeCopy.manageLabel, action: manageSubscription)
                .disabled(isBusy)
        case .trial, .yearly, .once:
            EmptyView()
        }
    }

    @ViewBuilder
    private var currentPlanRow: some View {
        if store.entitlementSnapshot.mode.requiresSubscriptionCheck {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
                title: store.planDetails.title,
                subtitle: store.planDetails.line(PlanDateStyle(locale: locale, calendar: calendar))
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

    @ViewBuilder
    private var subscriptionActions: some View {
        switch store.planDetails {
        case .trial, .yearly:
            KitActionRow(title: PersonalUpgradeCopy.manageLabel, action: manageSubscription)
            KitActionRow(title: PersonalUpgradeCopy.payOnceLabel, action: onOpenPlanPage)
        case .once(_?):
            KitActionRow(title: PersonalUpgradeCopy.cancelLabel, action: manageSubscription)
        case .none, .ended, .paymentFailed, .once(nil):
            EmptyView()
        }
    }

    private func restore() async -> LocalizedStringResource? {
        let outcome = await store.restorePurchases()
        return outcome == .restored
            ? store.planDetails.line(PlanDateStyle(locale: locale, calendar: calendar))
            : outcome.message
    }

    private func manageSubscription() {
        run { await store.manageSubscription() ? nil : PersonalUpgradeCopy.managementDidNotOpen }
    }

    private func run(_ action: @escaping () async -> LocalizedStringResource?) {
        guard !isBusy else {
            return
        }
        isBusy = true
        message = nil
        Task {
            message = await action()
            isBusy = false
        }
    }
}
