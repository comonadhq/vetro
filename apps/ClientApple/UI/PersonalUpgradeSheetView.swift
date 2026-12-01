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

                Section("Plans") {
                    planRow(
                        productID: .personalYearly,
                        subtitle: "Annual subscription with unlimited Macs and Device Groups"
                    )
                    planRow(
                        productID: .personalLifetime,
                        subtitle: "One-time unlock for unlimited Macs and Device Groups"
                    )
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

    private func planRow(productID: StoreKitProductID, subtitle: String) -> some View {
        let info = store.availableProducts.first { $0.id == productID.rawValue }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(info?.displayName ?? productID.fallbackTitle)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(info?.displayPrice ?? productID.fallbackPrice) {
                buy(productID)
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
