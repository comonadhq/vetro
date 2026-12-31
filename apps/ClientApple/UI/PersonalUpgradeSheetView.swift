import SwiftUI

private let palette = KitPalette.standard

struct PersonalUpgradeSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @State private var selectedID: StoreKitProductID?
    @State private var isBusy = false

    var body: some View {
        KitSheet(title: PersonalUpgradeCopy.title, onClose: close) {
            TimelineView(.everyMinute) { _ in
                page(
                    PaymentPageState(
                        load: store.productLoad,
                        details: store.planDetails,
                        now: store.entitlementAdapter.currentDate(),
                        calendar: calendar
                    )
                )
            }
        }
        .task {
            await store.loadStoreProducts()
        }
        .task {
            await store.followSubscription()
        }
        .kitAnnouncing(notice)
    }

    private var dateStyle: PlanDateStyle {
        PlanDateStyle(locale: locale, calendar: calendar)
    }

    @ViewBuilder
    private func page(_ state: PaymentPageState) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            KitScrollPage {
                headline
                planSection(state)
                if store.payment.restoreMessage == nil {
                    checkout(state)
                } else {
                    mainAction(state, layout: AnyLayout(VStackLayout(spacing: 12)))
                }
                benefits(state)
                if store.payment.restoreMessage != nil {
                    noticeLabel
                }
                restoreCard
                PlanDisclosureView(summary: disclosure(state))
            }
        } else if verticalSizeClass == .compact {
            HStack(alignment: .top, spacing: 0) {
                KitScrollPage {
                    headline
                    benefits(state)
                }
                KitScrollPage {
                    planSection(state)
                    restoreCard
                    PlanDisclosureView(summary: disclosure(state))
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                checkout(state, layout: AnyLayout(HStackLayout(spacing: 2 * KitMetrics.rowInset)))
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 8)
                    .background { KitBottomEdge(fades: false) }
            }
        } else {
            KitScrollPage {
                headline
                benefits(state)
                planSection(state)
                restoreCard
                PlanDisclosureView(summary: disclosure(state))
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                checkout(state)
                    .frame(maxWidth: KitMetrics.sheetWidth)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background { KitBottomEdge() }
            }
        }
    }

    private var headline: some View {
        Text(store.planDetails.pageLine(dateStyle))
            .font(.title3.bold())
            .foregroundStyle(palette.textPrimary.color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, KitMetrics.rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func benefits(_ state: PaymentPageState) -> some View {
        if state.sellsPlan {
            PlanBenefitList()
                .padding(.horizontal, KitMetrics.rowInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var notice: LocalizedStringResource? {
        let waiting = store.entitlementSnapshot.hasPendingPurchase ? PersonalUpgradeCopy.pendingLabel : nil
        return store.payment.purchaseMessage ?? store.payment.restoreMessage ?? waiting
    }

    private func planSection(_ state: PaymentPageState) -> some View {
        KitSection(footer: state.sellsPlan ? countryFooter : nil) {
            switch state {
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(PersonalUpgradeCopy.loadingLabel)
                        .foregroundStyle(palette.textSecondary.color)
                }
                .frame(maxWidth: .infinity, minHeight: 52)
            case let .failed(failure):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: failure.message
                )
                KitActionRow(title: PersonalUpgradeCopy.retryLabel) {
                    Task { await store.loadStoreProducts() }
                }
            case let .offers(offers):
                let selected = selectedOffer(in: offers)
                ForEach(offers) { offer in
                    PaymentOfferRow(
                        offer: offer,
                        isSelected: offers.count == 1 ? nil : offer == selected
                    ) {
                        selectedID = offer.productID
                    }
                    .disabled(isBusy)
                }
            case .fixPayment, .cancelSubscription, .nothingToPay:
                EmptyView()
            }
            ForEach(ClientLegalLinks.upgradeSheetLinks) { link in
                ClientLegalLinkRow(link: link)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("upgrade.plansSection")
    }

    private func checkout(
        _ state: PaymentPageState,
        layout: AnyLayout = AnyLayout(VStackLayout(spacing: 12))
    ) -> some View {
        VStack(spacing: 12) {
            noticeLabel
            mainAction(state, layout: layout)
        }
    }

    @ViewBuilder
    private var noticeLabel: some View {
        if let notice {
            Label {
                Text(notice)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(KitPalette.standard.textAction.color)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.textPrimary.color)
            .accessibilityIdentifier("upgrade.notice")
        }
    }

    @ViewBuilder
    private func mainAction(_ state: PaymentPageState, layout: AnyLayout) -> some View {
        switch state {
        case let .offers(offers):
            if let offer = selectedOffer(in: offers) {
                layout {
                    Text(offer.chargeLine(dateStyle))
                        .font(.subheadline)
                        .foregroundStyle(palette.textPrimary.color)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                    KitPrimaryButton(title: offer.buttonTitle) {
                        buy(offer.productID)
                    }
                    .disabled(isBusy)
                    .accessibilityIdentifier("upgrade.buy")
                }
            }
        case .fixPayment:
            KitPrimaryButton(title: PersonalUpgradeCopy.manageLabel, action: manageSubscription)
                .disabled(isBusy)
        case .cancelSubscription:
            KitPrimaryButton(title: PersonalUpgradeCopy.cancelLabel, action: manageSubscription)
                .disabled(isBusy)
        case .loading, .failed, .nothingToPay:
            EmptyView()
        }
    }

    private var restoreCard: some View {
        KitCard {
            KitActionRow(title: PersonalUpgradeCopy.restoreLabel, action: restorePurchases)
                .disabled(isBusy)
                .home(.restorePurchases)
        }
    }

    private var countryFooter: LocalizedStringResource? {
        guard case let .loaded(_, countryCode) = store.productLoad else {
            return nil
        }
        return PersonalUpgradeCopy.appStoreCountryLine(countryCode: countryCode)
    }

    private func selectedOffer(in offers: [PaymentOffer]) -> PaymentOffer? {
        offers.first { $0.productID == selectedID } ?? offers.first
    }

    private func disclosure(_ state: PaymentPageState) -> LocalizedStringResource {
        let offers: [PaymentOffer] = switch state {
        case let .offers(loaded):
            loaded
        case .loading, .failed, .fixPayment, .cancelSubscription, .nothingToPay:
            []
        }
        let yearly = offers.first { $0.productID == .personalYearly }
        let once = offers.first { $0.productID == .personalLifetime }
        return PlanDisclosureCopy.summary(
            yearlyPrice: yearly?.price,
            oncePrice: once?.price,
            trialEnds: yearly?.trial?.firstPayment,
            style: dateStyle
        )
    }

    private func close() {
        store.closePlanPage()
        dismiss()
    }

    private func buy(_ productID: StoreKitProductID) {
        run { await store.purchasePersonal(productID) }
    }

    private func restorePurchases() {
        run { await store.restorePurchases() }
    }

    private func manageSubscription() {
        run { await store.manageSubscription() }
    }

    private func run(_ action: @escaping () async -> some Sendable) {
        guard !isBusy else {
            return
        }
        isBusy = true
        Task {
            _ = await action()
            isBusy = false
        }
    }
}

private struct PlanBenefitList: View {
    @ScaledMetric(relativeTo: .subheadline) private var glyphWidth: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            benefit("macbook.and.iphone", "All your Macs, on iPhone and iPad")
            benefit("network", "At home and away, over your own network")
            benefit("sparkles", "Every function, and later ones that run on your own devices")
        }
        .font(.subheadline)
    }

    private func benefit(_ systemImage: String, _ text: LocalizedStringResource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: systemImage)
                    .foregroundStyle(KitTint.blue.color)
                    .frame(width: glyphWidth)
                    .accessibilityHidden(true)
            }
            Text(text)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PaymentOfferRow: View {
    let offer: PaymentOffer
    let isSelected: Bool?
    let select: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if isSelected == nil {
            content
                .accessibilityElement(children: .combine)
        } else {
            Button(action: select) {
                content
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected == true ? [.isButton, .isSelected] : .isButton)
        }
    }

    private var content: some View {
        layout {
            if let isSelected {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(
                        isSelected ? .white : palette.textSecondary.color,
                        KitTint.blue.color
                    )
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: offer.name)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                Text(offer.priceLine)
                    .font(.title.bold())
                    .foregroundStyle(palette.textPrimary.color)
                if let termsLine = offer.termsLine {
                    Text(termsLine)
                        .font(.subheadline)
                        .foregroundStyle(palette.textPrimary.color)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 14)
        .contentShape(.rect)
    }

    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
    }
}
