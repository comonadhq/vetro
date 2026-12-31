import Foundation

struct PaymentFlow {
    var subscription: SubscriptionRecord?
    var isBuying = false
    var isAtTheStore = false
    var purchaseMessage: LocalizedStringResource?
    var restoreMessage: LocalizedStringResource?
    var renewalCheck: Task<Void, Never>?
    var macAfterPlan: MacAfterPlan?
    var proof: MacProof?
    fileprivate var startedReads = 0
    fileprivate var appliedRead = 0
}

enum RenewalWarningPreference {
    static let storageKey = "uk.co.comonad.vetro.client.renewalWarningShownFor"

    static func wasShown(for subscription: SubscriptionRecord, in defaults: UserDefaults?) -> Bool {
        defaults?.object(forKey: storageKey) as? Date == subscription.endsAt
    }

    static func save(_ subscription: SubscriptionRecord, to defaults: UserDefaults?) {
        defaults?.set(subscription.endsAt, forKey: storageKey)
    }
}

extension WorkspaceStore {
    private var warningDefaults: UserDefaults? {
        productivityConfig.gestureGuideDefaults
    }

    var planDetails: PlanDetails {
        entitlementSnapshot.isUnanswered ? .unanswered : PlanDetails(
            entitlementSnapshot.plan,
            subscription: payment.subscription,
            now: entitlementAdapter.currentDate()
        )
    }

    func openPlanPageAfterSettings() {
        if case .paymentFailed = planDetails {
            shownFunction = .restorePurchases
        }
        showPlanPage()
    }

    func loadStoreProducts() async {
        productLoad = nil
        productLoad = await entitlementAdapter.loadProducts()
    }

    func loadSubscription() async {
        payment.startedReads += 1
        let read = payment.startedReads
        let latest = await entitlementAdapter.latestSubscription()
        guard read > payment.appliedRead else {
            return
        }
        payment.appliedRead = read
        payment.subscription = latest
        if planDetails == .once(subscriptionRenewsAt: nil) {
            isPlanPagePresented = false
            openMacAfterPlan()
        }
    }

    func followSubscription() async {
        await loadSubscription()
        for await _ in await entitlementAdapter.subscriptionChanges() {
            await loadSubscription()
        }
    }

    func startRenewalCheck() {
        guard entitlementSnapshot.plan == .once,
              entitlementAdapter.entitlementMode.requiresSubscriptionCheck,
              !payment.isBuying
        else {
            return
        }
        payment.renewalCheck = Task {
            await loadSubscription()
            guard case .once(_?) = planDetails,
                  let subscription = payment.subscription,
                  !RenewalWarningPreference.wasShown(for: subscription, in: warningDefaults),
                  !isPlanPagePresented, !payment.isBuying, operationState != .pairing
            else {
                return
            }
            openPlanPage()
        }
    }

    func closePlanPage() {
        rememberRenewalWarning()
        payment.purchaseMessage = nil
        payment.restoreMessage = nil
        isPlanPagePresented = false
        forgetMacAfterPlan()
        openMacAfterPlan()
    }

    private func rememberRenewalWarning() {
        if case .once(_?) = planDetails, let subscription = payment.subscription {
            RenewalWarningPreference.save(subscription, to: warningDefaults)
        }
    }

    @discardableResult
    func purchasePersonal(_ productID: StoreKitProductID) async -> PurchaseOutcome {
        defer { openMacAfterPlan() }
        let hadPlan = planAccess == .open
        let hadPage = isPlanPagePresented
        payment.purchaseMessage = nil
        payment.restoreMessage = nil
        payment.isBuying = true
        payment.isAtTheStore = true
        let outcome = await entitlementAdapter.purchase(productID: productID)
        payment.isAtTheStore = false
        await refreshEntitlement()
        await loadSubscription()
        payment.isBuying = false
        guard outcome == .unlocked else {
            if case let .failed(failure) = outcome {
                payment.purchaseMessage = failure.message
            }
            if !hadPlan, planAccess == .open {
                isPlanPagePresented = false
            } else if hadPage, outcome != .userCancelled {
                isPlanPagePresented = true
            }
            startRenewalCheck()
            return outcome
        }
        if case .once(_?) = planDetails {
            isPlanPagePresented = true
            await manageSubscription()
        } else {
            isPlanPagePresented = false
        }
        return outcome
    }

    func restorePurchases() async -> RestoreOutcome {
        let hadPage = isPlanPagePresented
        payment.purchaseMessage = nil
        payment.restoreMessage = nil
        let restored = await entitlementAdapter.restorePurchases(known: entitlementSnapshot.plan)
        await applyEntitlementSnapshot(restored.snapshot)
        await loadSubscription()
        payment.restoreMessage = restored.outcome.message
        if hadPage, payment.restoreMessage != nil {
            isPlanPagePresented = true
        }
        return restored.outcome
    }

    @discardableResult
    func manageSubscription() async -> Bool {
        payment.purchaseMessage = nil
        let didOpen = await entitlementAdapter.openSubscriptionManagement()
        if didOpen {
            rememberRenewalWarning()
        } else {
            payment.purchaseMessage = PersonalUpgradeCopy.managementDidNotOpen
        }
        await loadSubscription()
        return didOpen
    }
}
