import Foundation
import Synchronization
@testable import VetroClient

extension StoreKitBillingClient {
    func latestSubscription() async -> SubscriptionRecord? {
        nil
    }

    func subscriptionChanges() -> AsyncStream<Void> {
        AsyncStream { $0.finish() }
    }

    func openSubscriptionManagement() async throws {
        throw StoreFailure.noAnswer
    }
}

final class CountingStoreKitClient: StoreKitBillingClient, Sendable {
    private struct State {
        var callCount = 0
        var verifiedEntitlements: [VerifiedEntitlement] = []
        var nextPurchaseResult: StoreKitPurchaseResult = .userCancelled
        var subscription: SubscriptionRecord?
        var managementOpenings = 0
        var syncError: (any Error)?
        var purchaseError: (any Error)?
        var duringDialog: (@Sendable () async -> Void)?
        var changes: AsyncStream<Void>.Continuation?
    }

    private let state = Mutex(State())

    var callCount: Int {
        state.withLock { $0.callCount }
    }

    var managementOpenings: Int {
        state.withLock { $0.managementOpenings }
    }

    func setSubscription(_ subscription: SubscriptionRecord?) {
        state.withLock { $0.subscription = subscription }
    }

    func setPurchaseError(_ error: (any Error)?) {
        state.withLock { $0.purchaseError = error }
    }

    func setDuringDialog(_ action: @escaping @Sendable () async -> Void) {
        state.withLock { $0.duringDialog = action }
    }

    var hasSubscriptionListener: Bool {
        state.withLock { $0.changes != nil }
    }

    func sendSubscriptionChange() {
        state.withLock { $0.changes }?.yield()
    }

    func setSyncError(_ error: (any Error)?) {
        state.withLock { $0.syncError = error }
    }

    func setVerifiedProductIDs(_ ids: Set<String>) {
        state.withLock {
            $0.verifiedEntitlements = ids.map { id in
                VerifiedEntitlement(
                    productID: id,
                    expirationDate: id == StoreKitProductID.personalYearly.rawValue ? .distantFuture : nil
                )
            }
        }
    }

    func setVerifiedEntitlements(_ entitlements: [VerifiedEntitlement]) {
        state.withLock { $0.verifiedEntitlements = entitlements }
    }

    func setNextPurchaseResult(_ result: StoreKitPurchaseResult) {
        state.withLock { $0.nextPurchaseResult = result }
    }

    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo] {
        state.withLock { $0.callCount += 1 }
        return ids.map { id in
            StoreKitProductInfo(
                id: id,
                displayName: id == StoreKitProductID.personalYearly.rawValue ? "Vetro Yearly" : "Vetro One-Time",
                displayPrice: id == StoreKitProductID.personalYearly.rawValue ? "$24.99" : "$49.99",
                freeTrial: id == StoreKitProductID.personalYearly.rawValue ? DateComponents(day: 3) : nil
            )
        }
    }

    func storefrontCountryCode() async -> String? {
        state.withLock { $0.callCount += 1 }
        return nil
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        state.withLock { current in
            current.callCount += 1
            return current.verifiedEntitlements
        }
    }

    func purchase(productID _: String) async throws -> StoreKitPurchaseResult {
        let current = state.withLock { current in
            current.callCount += 1
            return current
        }
        await current.duringDialog?()
        if let error = current.purchaseError {
            throw error
        }
        return current.nextPurchaseResult
    }

    func latestSubscription() async -> SubscriptionRecord? {
        state.withLock { current in
            current.callCount += 1
            return current.subscription
        }
    }

    func subscriptionChanges() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        state.withLock { current in
            current.callCount += 1
            current.changes = continuation
        }
        return stream
    }

    func openSubscriptionManagement() async throws {
        state.withLock { current in
            current.callCount += 1
            current.managementOpenings += 1
        }
    }

    func syncAppStore() async throws {
        let current = state.withLock { current in
            current.callCount += 1
            return current
        }
        await current.duringDialog?()
        if let error = current.syncError {
            throw error
        }
    }

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange _: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        state.withLock { $0.callCount += 1 }
        onReady()
        return Task {}
    }
}
