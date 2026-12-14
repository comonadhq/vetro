import SwiftUI

private let palette = KitPalette.standard

struct PersonalUpgradeSheetView: View {
    let store: WorkspaceStore
    let reason: UpgradePromptReason
    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false
    @State private var statusMessage: LocalizedStringResource?

    var body: some View {
        KitSheet(
            title: PersonalUpgradeCopy.title,
            onClose: {
                store.upgradePromptReason = nil
                dismiss()
            },
            content: {
                KitScrollPage {
                    KitSection(footer: PersonalUpgradeCopy.readOnlyNote) {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
                            title: reason.headline,
                            subtitle: PersonalUpgradeCopy.subtitle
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

                    if let statusMessage {
                        KitCard {
                            KitRow(title: statusMessage)
                        }
                    }

                    KitSection(header: "Plans", footer: countryFooter) {
                        plans
                        ForEach(ClientLegalLinks.upgradeSheetLinks) { link in
                            ClientLegalLinkRow(link: link)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("upgrade.plansSection")

                    KitCard {
                        KitActionRow(title: PersonalUpgradeCopy.restoreLabel) {
                            restorePurchases()
                        }
                        .disabled(isBusy)
                    }
                }
            }
        )
        .task {
            await store.loadStoreProducts()
        }
    }

    private var countryFooter: LocalizedStringResource? {
        guard case let .loaded(_, countryCode) = store.productLoad else {
            return nil
        }
        return PersonalUpgradeCopy.appStoreCountryLine(countryCode: countryCode)
    }

    @ViewBuilder
    private var plans: some View {
        switch store.productLoad {
        case nil:
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading plans...")
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        case let .loaded(products, _):
            let rows = PersonalUpgradePlanRow.rows(for: products)
            if rows.isEmpty {
                KitRow(title: PersonalUpgradeCopy.noPlansForSale)
            } else {
                ForEach(rows) { row in
                    planRow(row)
                }
            }
        case let .failed(failure):
            switch failure {
            case .noPlansForSale:
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                    title: PersonalUpgradeCopy.pricesUnavailable,
                    subtitle: PersonalUpgradeCopy.noPlansForSale
                )
            case let .storeError(detail):
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                    title: PersonalUpgradeCopy.pricesUnavailable,
                    verbatimSubtitle: detail
                )
            }
            KitActionRow(title: PersonalUpgradeCopy.retryLabel) {
                Task { await store.loadStoreProducts() }
            }
            .disabled(isBusy)
        }
    }

    private func planRow(_ row: PersonalUpgradePlanRow) -> some View {
        KitRow(
            glyph: KitRowGlyph(
                systemImage: row.productID == .personalLifetime ? "infinity" : "calendar",
                tint: row.productID == .personalLifetime ? .purple : .blue
            ),
            verbatimTitle: row.title,
            subtitle: row.productID.planSubtitle,
            action: isBusy ? nil : { buy(row.productID) },
            trailing: {
                Text(verbatim: row.price)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(KitTint.blue.color, in: .capsule)
            }
        )
        .opacity(isBusy ? 0.55 : 1)
    }

    private func buy(_ productID: StoreKitProductID) {
        guard !isBusy else {
            return
        }
        isBusy = true
        statusMessage = nil
        Task {
            defer { isBusy = false }
            let outcome = await store.purchasePersonal(productID)
            switch outcome {
            case .unlocked:
                dismiss()
            case .pending:
                statusMessage = PersonalUpgradeCopy.pendingLabel
            case .userCancelled:
                statusMessage = nil
            case let .failed(failure):
                statusMessage = failure.localizedMessage
            }
        }
    }

    private func restorePurchases() {
        guard !isBusy else {
            return
        }
        isBusy = true
        statusMessage = nil
        Task {
            defer { isBusy = false }
            await store.restorePurchases()
            if store.entitlementSnapshot.hasUnlimitedHosts {
                dismiss()
            } else {
                statusMessage = "No active Vetro Personal purchase was found."
            }
        }
    }
}

struct PersonalUpgradePlanRow: Identifiable {
    let productID: StoreKitProductID
    let title: String
    let price: String

    var id: String {
        productID.rawValue
    }

    static func rows(for products: [StoreKitProductInfo]) -> [Self] {
        StoreKitProductID.allCases.compactMap { productID in
            products.first { $0.id == productID.rawValue }.map { product in
                Self(productID: productID, title: product.displayName, price: product.displayPrice)
            }
        }
    }
}
