import SwiftUI

struct PersonalUpgradeSheetView: View {
    let store: WorkspaceStore
    let reason: UpgradePromptReason
    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(reason.headline)
                            .font(.headline)
                        Text(PersonalUpgradeCopy.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(PersonalUpgradeCopy.readOnlyNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                if store.entitlementSnapshot.hasPendingPurchase {
                    Section {
                        Label(PersonalUpgradeCopy.pendingLabel, systemImage: "clock.badge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    plans
                } header: {
                    Text("Plans")
                } footer: {
                    if case let .loaded(_, countryCode) = store.productLoad,
                       let countryLine = PersonalUpgradeCopy.appStoreCountryLine(countryCode: countryCode) {
                        Text(countryLine)
                    }
                }

                Section {
                    Button(PersonalUpgradeCopy.restoreLabel) {
                        restorePurchases()
                    }
                    .disabled(isBusy)
                }
            }
            .navigationTitle(PersonalUpgradeCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        store.upgradePromptReason = nil
                        dismiss()
                    }
                }
            }
            .task {
                await store.loadStoreProducts()
            }
        }
    }

    @ViewBuilder
    private var plans: some View {
        switch store.productLoad {
        case nil:
            ProgressView()
        case let .loaded(products, _):
            ForEach(PersonalUpgradePlanRow.rows(for: products)) { row in
                planRow(row)
            }
        case let .failed(reason):
            VStack(alignment: .leading, spacing: 4) {
                Text(PersonalUpgradeCopy.pricesUnavailable)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(PersonalUpgradeCopy.retryLabel) {
                Task { await store.loadStoreProducts() }
            }
            .disabled(isBusy)
        }
    }

    private func planRow(_ row: PersonalUpgradePlanRow) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.subheadline.weight(.semibold))
                Text(row.productID.planSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(row.price) {
                buy(row.productID)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(isBusy)
        }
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
            case let .failed(reason):
                statusMessage = reason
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
