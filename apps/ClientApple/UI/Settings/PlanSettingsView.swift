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
            .home(.vetroPlan)

            if store.entitlementSnapshot.hasPendingPurchase {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .caution),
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
                    }
                    .disabled(isBusy)
                }
            }

            KitSection(header: ClientLegalLinks.sectionTitle) {
                ForEach(ClientLegalLinks.planSettingsLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }
            .home(.legalTexts)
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
        case .unanswered, .trial, .yearly, .once:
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
            KitActionRow(title: store.planDetails.subscriptionLabel, action: manageSubscription)
            KitActionRow(title: PersonalUpgradeCopy.payOnceLabel, action: onOpenPlanPage)
        case .once(_?):
            KitActionRow(title: PersonalUpgradeCopy.cancelLabel, action: manageSubscription)
        case .paymentFailed:
            KitRow(title: PersonalUpgradeCopy.restoreLabel, action: onOpenPlanPage) { KitChevron() }
            KitActionRow(title: PersonalUpgradeCopy.cancelLabel, action: manageSubscription)
        case .unanswered, .none, .ended, .once(nil):
            EmptyView()
        }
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
