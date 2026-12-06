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
                    ForEach(PersonalUpgradePlanRow.rows(for: store.availableProducts)) { row in
                        planRow(row)
                    }
                } header: {
                    Text("Plans")
                } footer: {
                    if let countryLine = PersonalUpgradeCopy.appStoreCountryLine(
                        countryCode: store.storefrontCountryCode
                    ) {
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
        StoreKitProductID.allCases.map { productID in
            let product = products.first { $0.id == productID.rawValue }
            return Self(
                productID: productID,
                title: product?.displayName ?? productID.fallbackTitle,
                price: product?.displayPrice ?? productID.fallbackPrice
            )
        }
    }
}
