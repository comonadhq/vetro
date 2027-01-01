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
}

struct ClientEntitlementSnapshot: Equatable, Sendable {
    let mode: EntitlementMode
    let plan: PlanState
    let hasPendingPurchase: Bool
    var readNumber = 0

    static func initial(for mode: EntitlementMode = EntitlementMode.buildDefault) -> Self {
        Self(mode: mode, plan: .none, hasPendingPurchase: false)
    }

    var isUnanswered: Bool {
        mode.requiresSubscriptionCheck && readNumber == 0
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
        guard AppStore.canMakePayments else {
            throw StoreFailure.purchasesOff
        }
        var loaded: [StoreKitProductInfo] = []
        for product in try await Product.products(for: ids) {
            await loaded.append(
                StoreKitProductInfo(
                    id: product.id,
                    displayName: product.displayName,
                    displayPrice: product.displayPrice,
                    monthlyPrice: monthlyPrice(of: product),
                    freeTrial: freeTrial(of: product)
                )
            )
        }
        return loaded
    }

    private func monthlyPrice(of product: Product) -> String? {
        guard product.subscription?.subscriptionPeriod == .yearly else {
            return nil
        }
        return (product.price / 12).formatted(product.priceFormatStyle)
    }

    private func freeTrial(of product: Product) async -> DateComponents? {
        guard let subscription = product.subscription,
              let offer = subscription.introductoryOffer,
              offer.paymentMode == .freeTrial,
              await subscription.isEligibleForIntroOffer
        else {
            return nil
        }
        return DateComponents(subscriptionPeriod: offer.period)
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
        if !entitlements.contains(where: { $0.productID == StoreKitProductID.personalLifetime.rawValue }),
           let oneTimePayment = await Transaction.latest(for: StoreKitProductID.personalLifetime.rawValue),
           let entitlement = await openEntitlement(oneTimePayment, isListed: false) {
            entitlements.append(entitlement)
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

    func latestSubscription() async -> SubscriptionRecord? {
        guard case let .verified(transaction) = await Transaction
            .latest(for: StoreKitProductID.personalYearly.rawValue),
            let paidUntil = transaction.expirationDate
        else {
            return nil
        }
        let status = await transaction.subscriptionStatus
        let renewalInfo: Product.SubscriptionInfo.RenewalInfo? =
            if case let .verified(info) = status?.renewalInfo {
                info
            } else {
                nil
            }
        return SubscriptionRecord(
            endsAt: transaction.revocationDate ?? renewalInfo?.gracePeriodExpirationDate ?? paidUntil,
            isFreeTrial: transaction.offer?.paymentMode == .freeTrial,
            renewal: SubscriptionRecord.Renewal(state: status?.state, willAutoRenew: renewalInfo?.willAutoRenew)
        )
    }

    func subscriptionChanges() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                for await _ in Product.SubscriptionInfo.Status.updates {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func purchase(productID: String) async throws -> StoreKitPurchaseResult {
        guard let product = try await Product.products(for: [productID]).first else {
            throw StoreFailure.notForSale
        }
        #if canImport(UIKit)
            let result = try await product.purchase(confirmIn: activeScene())
        #else
            let result = try await product.purchase()
        #endif
        switch result {
        case let .success(verification):
            guard case let .verified(transaction) = verification,
                  let entitlement = await openEntitlement(verification, isListed: true)
            else {
                throw StoreFailure.unverified
            }
            await transaction.finish()
            return .verified(entitlement)
        case .pending:
            return .pending
        case .userCancelled:
            return .userCancelled
        @unknown default:
            throw StoreFailure.noAnswer
        }
    }

    func openSubscriptionManagement() async throws {
        #if canImport(UIKit)
            try await AppStore.showManageSubscriptions(in: activeScene())
        #else
            throw StoreFailure.noAnswer
        #endif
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
        private func activeScene() throws -> UIWindowScene {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else {
                throw StoreFailure.noAnswer
            }
            return scene
        }
    #endif
}

actor StoreKitEntitlementAdapter {
    let entitlementMode: EntitlementMode
    nonisolated let currentDate: @Sendable () -> Date
    private let billingClient: any StoreKitBillingClient
    private(set) var storeKitCallCount = 0
    private var pendingProductIDs: Set<StoreKitProductID> = []
    private var boughtBeforeListed: VerifiedEntitlement?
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
        let listed = await readTheCallerCannotCancel.value
        if listed.contains(where: { $0.productID == boughtBeforeListed?.productID }) {
            boughtBeforeListed = nil
        }
        let entitlements = listed + [boughtBeforeListed].compactMap(\.self)
        let plan = Self.plan(from: entitlements, now: currentDate())
        switch plan {
        case .none:
            break
        case .yearly:
            pendingProductIDs.remove(.personalYearly)
        case .once:
            pendingProductIDs = []
        }
        return ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            plan: plan,
            hasPendingPurchase: !pendingProductIDs.isEmpty,
            readNumber: readNumber
        )
    }

    func loadProducts() async -> StoreProductLoad {
        guard entitlementMode.requiresSubscriptionCheck else {
            return .loaded([], storefrontCountryCode: nil)
        }
        storeKitCallCount += 1
        do {
            let loaded = try await billingClient.loadProducts(ids: StoreKitProductID.allCases.map(\.rawValue))
            guard !loaded.isEmpty else {
                return .failed(.notForSale)
            }
            return await .loaded(
                loaded.sorted { $0.id < $1.id },
                storefrontCountryCode: billingClient.storefrontCountryCode()
            )
        } catch {
            return .failed(StoreFailure(error))
        }
    }

    func latestSubscription() async -> SubscriptionRecord? {
        guard entitlementMode.requiresSubscriptionCheck else {
            return nil
        }
        storeKitCallCount += 1
        let readTheCallerCannotCancel = Task { await billingClient.latestSubscription() }
        return await readTheCallerCannotCancel.value
    }

    func subscriptionChanges() -> AsyncStream<Void> {
        guard entitlementMode.requiresSubscriptionCheck else {
            return AsyncStream { $0.finish() }
        }
        storeKitCallCount += 1
        return billingClient.subscriptionChanges()
    }

    func openSubscriptionManagement() async -> Bool {
        guard entitlementMode.requiresSubscriptionCheck else {
            return false
        }
        storeKitCallCount += 1
        do {
            try await billingClient.openSubscriptionManagement()
            return true
        } catch {
            return false
        }
    }

    func purchase(productID: StoreKitProductID) async -> PurchaseOutcome {
        guard entitlementMode.requiresSubscriptionCheck else {
            return .failed(.notForSale)
        }
        storeKitCallCount += 1
        do {
            switch try await billingClient.purchase(productID: productID.rawValue) {
            case let .verified(entitlement):
                boughtBeforeListed = entitlement
                return .unlocked
            case .pending:
                pendingProductIDs.insert(productID)
                return .pending
            case .userCancelled:
                return .userCancelled
            }
        } catch StoreKitError.userCancelled {
            return .userCancelled
        } catch {
            return .failed(StoreFailure(error))
        }
    }

    func restorePurchases(known: PlanState) async -> (snapshot: ClientEntitlementSnapshot, outcome: RestoreOutcome) {
        guard entitlementMode.requiresSubscriptionCheck else {
            return (.initial(for: .selfBuilt), .restored)
        }
        storeKitCallCount += 1
        var syncOutcome: RestoreOutcome?
        do {
            try await billingClient.syncAppStore()
        } catch StoreKitError.userCancelled {
            syncOutcome = .userCancelled
        } catch {
            syncOutcome = .failed(StoreFailure(error))
        }
        let snapshot = await verifyEntitlement()
        switch (known, snapshot.plan) {
        case (.none, .yearly), (.none, .once), (.yearly, .once):
            return (snapshot, .restored)
        default:
            if let syncOutcome {
                return (snapshot, syncOutcome)
            }
            let subscription = await latestSubscription()
            return (snapshot, snapshot.plan == .none && subscription == nil ? .nothingFound : .nothingElse)
        }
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
