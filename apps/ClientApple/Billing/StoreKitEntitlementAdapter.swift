import CoreProtocol
import Foundation
import StoreKit
import TransportCore
#if canImport(UIKit)
    import UIKit
#endif

enum PlanState: Equatable, Sendable {
    case none
    case yearly(endsAt: Date)
    case once
}

enum PlanAccess: Equatable, Sendable {
    case open
    case needsPlan
}

func planAccess(_ mode: EntitlementMode, _ plan: PlanState, at now: Date) -> PlanAccess {
    switch (mode, plan) {
    case (.selfBuilt, _), (.storeKitManaged, .once):
        .open
    case let (.storeKitManaged, .yearly(endsAt)):
        endsAt > now ? .open : .needsPlan
    case (.storeKitManaged, .none):
        .needsPlan
    }
}

enum StoreKitProductID: String, CaseIterable, Sendable {
    case personalYearly = "uk.co.comonad.vetro.personal.yearly"
    case personalLifetime = "uk.co.comonad.vetro.personal.lifetime"

    var planSubtitle: LocalizedStringResource {
        switch self {
        case .personalYearly:
            "Yearly subscription for unlimited Macs, Device Groups and your own Cloudflare Tunnel"
        case .personalLifetime:
            "One-time purchase for unlimited Macs, Device Groups and your own Cloudflare Tunnel"
        }
    }
}

struct ClientEntitlementSnapshot: Equatable, Sendable {
    let mode: EntitlementMode
    let plan: PlanState
    let hasPendingPurchase: Bool
    var readNumber = 0

    static func initial(for mode: EntitlementMode = EntitlementMode.buildDefault) -> Self {
        Self(mode: mode, plan: .none, hasPendingPurchase: false)
    }

    func access(at now: Date) -> PlanAccess {
        planAccess(mode, plan, at: now)
    }
}

struct LiveStoreKitBillingClient: StoreKitBillingClient {
    private let currentDate: @Sendable () -> Date
    private let renewalTolerance: TimeInterval

    init(currentDate: @escaping @Sendable () -> Date = { Date() }, renewalTolerance: TimeInterval = 60) {
        self.currentDate = currentDate
        self.renewalTolerance = renewalTolerance
    }

    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo] {
        let products = try await Product.products(for: ids)
        return products.map { product in
            StoreKitProductInfo(
                id: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice
            )
        }
    }

    func storefrontCountryCode() async -> String? {
        await Storefront.current?.countryCode
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        let lastYearlyPayment = await Transaction.latest(for: StoreKitProductID.personalYearly.rawValue)
        var entitlements: [VerifiedEntitlement] = []
        for await result in Transaction.currentEntitlements {
            if let entitlement = await openEntitlement(result, isListed: true) {
                entitlements.append(entitlement)
            }
        }
        if entitlements.isEmpty,
           let lastYearlyPayment,
           let entitlement = await openEntitlement(lastYearlyPayment, isListed: false) {
            entitlements.append(entitlement)
        }
        return entitlements
    }

    private func openEntitlement(
        _ result: VerificationResult<Transaction>,
        isListed: Bool
    ) async -> VerifiedEntitlement? {
        guard case let .verified(transaction) = result, transaction.revocationDate == nil else {
            return nil
        }
        guard let paidUntil = transaction.expirationDate else {
            return VerifiedEntitlement(productID: transaction.productID, expirationDate: nil)
        }
        let endsAt = await openUntil(paidUntil: paidUntil, isListed: isListed) {
            let state = await transaction.subscriptionStatus?.state
            return state == .subscribed || state == .inGracePeriod
        }
        return endsAt.map { VerifiedEntitlement(productID: transaction.productID, expirationDate: $0) }
    }

    func openUntil(paidUntil: Date, isListed: Bool, isActive: @Sendable () async -> Bool) async -> Date? {
        let now = currentDate()
        let renewalGapEnd = paidUntil.addingTimeInterval(renewalTolerance)
        if !isListed, paidUntil <= now, now < renewalGapEnd {
            return renewalGapEnd
        }
        if !isListed {
            guard await isActive() else {
                return nil
            }
        }
        return max(renewalGapEnd, now.addingTimeInterval(2 * renewalTolerance))
    }

    func purchase(productID: String) async throws -> StoreKitPurchaseResult {
        let products = try await Product.products(for: [productID])
        guard let product = products.first else {
            return .unverified(.productUnavailable(productID: productID))
        }
        #if canImport(UIKit)
            guard let result = try await purchaseInActiveScene(product) else {
                return .unverified(.appMustBeActive)
            }
        #else
            let result = try await product.purchase()
        #endif
        switch result {
        case let .success(verification):
            switch verification {
            case let .verified(transaction):
                await transaction.finish()
                return .verified(productID: transaction.productID)
            case let .unverified(_, verificationError):
                return .unverified(.unverified(verificationError.localizedDescription))
            }
        case .pending:
            return .pending
        case .userCancelled:
            return .userCancelled
        @unknown default:
            return .unverified(.unknownOutcome)
        }
    }

    func syncAppStore() async throws {
        try await AppStore.sync()
    }

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        Task.detached {
            var iterator = Transaction.updates.makeAsyncIterator()
            onReady()
            while !Task.isCancelled, let result = await iterator.next() {
                if Task.isCancelled {
                    break
                }
                if case let .verified(transaction) = result {
                    await transaction.finish()
                    if Task.isCancelled {
                        break
                    }
                    await onVerifiedChange()
                }
            }
        }
    }

    #if canImport(UIKit)
        @MainActor
        private func purchaseInActiveScene(_ product: Product) async throws -> Product.PurchaseResult? {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
            else {
                return nil
            }
            return try await product.purchase(confirmIn: scene)
        }
    #endif
}

actor StoreKitEntitlementAdapter {
    let entitlementMode: EntitlementMode
    nonisolated let currentDate: @Sendable () -> Date
    private let billingClient: any StoreKitBillingClient
    private(set) var storeKitCallCount = 0
    private var hasPendingPurchase = false
    private var updatesTask: Task<Void, Never>?

    init(
        entitlementMode: EntitlementMode = EntitlementMode.buildDefault,
        billingClient: any StoreKitBillingClient = LiveStoreKitBillingClient(),
        currentDate: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.entitlementMode = entitlementMode
        self.billingClient = billingClient
        self.currentDate = currentDate
    }

    func startObservingUpdates(onChange: @escaping @Sendable (ClientEntitlementSnapshot) async -> Void) async {
        guard entitlementMode.requiresSubscriptionCheck, updatesTask == nil else {
            return
        }
        await withCheckedContinuation { continuation in
            updatesTask = billingClient.observeTransactionUpdates(
                onReady: { continuation.resume() },
                onVerifiedChange: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updated = await self.verifyEntitlement()
                    await onChange(updated)
                }
            )
        }
    }

    var isObservingUpdates: Bool {
        updatesTask != nil
    }

    func stopObservingUpdates() async {
        guard let task = updatesTask else {
            return
        }
        task.cancel()
        await task.value
        if updatesTask == task {
            updatesTask = nil
        }
    }

    func hasPlan() async -> Bool {
        await verifyEntitlement().access(at: currentDate()) == .open
    }

    func verifyEntitlement() async -> ClientEntitlementSnapshot {
        guard entitlementMode.requiresSubscriptionCheck else {
            return ClientEntitlementSnapshot.initial(for: .selfBuilt)
        }
        storeKitCallCount += 1
        let readNumber = storeKitCallCount
        let readTheCallerCannotCancel = Task { await billingClient.currentVerifiedEntitlements() }
        let entitlements = await readTheCallerCannotCancel.value
        let plan = Self.plan(from: entitlements, now: currentDate())
        if plan != .none {
            hasPendingPurchase = false
        }
        return ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            plan: plan,
            hasPendingPurchase: hasPendingPurchase,
            readNumber: readNumber
        )
    }

    func loadProducts() async -> StoreProductLoad {
        guard entitlementMode.requiresSubscriptionCheck else {
            return .loaded([], storefrontCountryCode: nil)
        }
        storeKitCallCount += 1
        let loaded: [StoreKitProductInfo]
        do {
            loaded = try await billingClient.loadProducts(ids: StoreKitProductID.allCases.map(\.rawValue))
        } catch {
            return .failed(.storeError(error.localizedDescription))
        }
        guard !loaded.isEmpty else {
            return .failed(.noPlansForSale)
        }
        return await .loaded(
            loaded.sorted { $0.id < $1.id },
            storefrontCountryCode: billingClient.storefrontCountryCode()
        )
    }

    func purchase(productID: StoreKitProductID) async -> PurchaseOutcome {
        guard entitlementMode.requiresSubscriptionCheck else {
            return .unlocked
        }
        storeKitCallCount += 1
        do {
            let result = try await billingClient.purchase(productID: productID.rawValue)
            switch result {
            case .verified:
                hasPendingPurchase = false
                return .unlocked
            case .pending:
                hasPendingPurchase = true
                return .pending
            case .userCancelled:
                return .userCancelled
            case let .unverified(failure):
                return .failed(failure)
            }
        } catch {
            return .failed(.storeError(error.localizedDescription))
        }
    }

    func restorePurchases() async -> ClientEntitlementSnapshot {
        guard entitlementMode.requiresSubscriptionCheck else {
            return ClientEntitlementSnapshot.initial(for: .selfBuilt)
        }
        storeKitCallCount += 1
        try? await billingClient.syncAppStore()
        return await verifyEntitlement()
    }

    private static func plan(from entitlements: [VerifiedEntitlement], now: Date) -> PlanState {
        if entitlements.contains(where: { $0.productID == StoreKitProductID.personalLifetime.rawValue }) {
            return .once
        }
        let yearlyEnds = entitlements
            .filter { $0.productID == StoreKitProductID.personalYearly.rawValue }
            .compactMap(\.expirationDate)
        guard let endsAt = yearlyEnds.max(), endsAt > now else {
            return .none
        }
        return .yearly(endsAt: endsAt)
    }
}
