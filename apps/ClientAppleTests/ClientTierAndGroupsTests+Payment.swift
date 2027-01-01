import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import VetroClient

private let yearlyID = StoreKitProductID.personalYearly.rawValue
private let onceID = StoreKitProductID.personalLifetime.rawValue
private let boughtOnce = VerifiedEntitlement(productID: onceID, expirationDate: nil)
private let now = Date(timeIntervalSince1970: 1_798_124_400)
private let trialEnd = now.addingTimeInterval(3 * 86400)

struct OncePurchaseCase: Sendable {
    var renewal: SubscriptionRecord.Renewal?
    let openings: Int
    let staysOpen: Bool
}

struct SubscriberCase: Sendable {
    let isFreeTrial: Bool
    let renewal: SubscriptionRecord.Renewal
    let cancels: Bool
}

struct LockedPurchaseCase: Sendable {
    var error: (any Error)?
    let comesBack: Bool
    var line: LocalizedStringResource?
}

struct PurchaseErrorCase: Sendable {
    let error: any Error
    let outcome: PurchaseOutcome
}

struct RestoreCase: Sendable {
    var known: [VerifiedEntitlement] = []
    var subscription: SubscriptionRecord?
    var hasPaid = false
    var syncError: (any Error)?
    let outcome: RestoreOutcome
    var line: String?
}

extension ClientTierAndGroupsTests {
    @Test(
        "A first yearly purchase starts 3 free days, and the next one is sold with none [control:client-trial-store]"
    )
    func firstYearlyPurchaseStartsTheFreeDays() async throws {
        try await withCleanStoreKitSession { _ in
            let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged)
            #expect(await freeDays(of: adapter.loadProducts()) == [nil, 3])

            #expect(await adapter.purchase(productID: .personalYearly) == .unlocked)
            let subscription = try #require(await adapter.latestSubscription())
            #expect(subscription.isFreeTrial)
            #expect(subscription.renewal == .renews)
            #expect(abs(subscription.endsAt.timeIntervalSinceNow - 3 * 86400) < 60)
            #expect(await freeDays(of: adapter.loadProducts()) == [nil, nil])
        }
    }

    private func freeDays(of load: StoreProductLoad) -> [Int?] {
        guard case let .loaded(products, _) = load else {
            return []
        }
        return products.map { $0.freeTrial?.day }
    }

    @Test(
        "A one-time purchase opens the page of a subscription that renews one time [control:client-once-cancels-trial]",
        arguments: [
            OncePurchaseCase(renewal: .renews, openings: 1, staysOpen: true),
            OncePurchaseCase(renewal: .retriesPayment, openings: 1, staysOpen: true),
            OncePurchaseCase(renewal: .stops, openings: 0, staysOpen: false),
            OncePurchaseCase(openings: 0, staysOpen: false)
        ]
    )
    func oneTimePurchaseOpensTheSubscriptionPage(row: OncePurchaseCase) async {
        let billing = CountingStoreKitClient()
        billing
            .setSubscription(row.renewal.map { SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: $0) })
        billing.setNextPurchaseResult(.verified(boughtOnce))
        let store = makePaymentStore(billing)
        store.openPlanPage()

        await store.purchasePersonal(.personalLifetime)

        #expect(billing.managementOpenings == row.openings)
        #expect(store.isPlanPagePresented == row.staysOpen)
        #expect(store.planAccess == .open)
    }

    @Test(
        "A person whose subscription renews finds Cancel Subscription on the page Plan [control:client-plan-cancel]",
        arguments: [
            SubscriberCase(isFreeTrial: true, renewal: .renews, cancels: true),
            SubscriberCase(isFreeTrial: false, renewal: .renews, cancels: true),
            SubscriberCase(isFreeTrial: false, renewal: .retriesPayment, cancels: true),
            SubscriberCase(isFreeTrial: true, renewal: .stops, cancels: false),
            SubscriberCase(isFreeTrial: false, renewal: .stops, cancels: false)
        ]
    )
    func subscriberFindsCancelSubscription(row: SubscriberCase) async throws {
        let billing = CountingStoreKitClient()
        billing.setSubscription(SubscriptionRecord(
            endsAt: trialEnd,
            isFreeTrial: row.isFreeTrial,
            renewal: row.renewal
        ))
        billing.setNextPurchaseResult(.verified(VerifiedEntitlement(productID: yearlyID, expirationDate: trialEnd)))
        let store = makePaymentStore(billing)
        await store.purchasePersonal(.personalYearly)

        let lines = try await recognizeRenderedLines(
            in: PlanSettingsView(store: store, onOpenPlanPage: {}),
            style: .light
        )
        #expect(
            lines.contains { $0.text.contains("Cancel Subscription") } == row.cancels,
            "\(store.planDetails): \(lines)"
        )
    }

    @Test("The page closes when the person cancels the subscription that a one-time purchase replaces")
    func cancelAfterAOneTimePurchaseClosesThePage() async {
        let billing = CountingStoreKitClient()
        let trial = SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .renews)
        billing.setSubscription(trial)
        billing.setNextPurchaseResult(.verified(boughtOnce))
        let store = makePaymentStore(billing)
        store.openPlanPage()
        await store.purchasePersonal(.personalLifetime)
        #expect(store.planDetails == .once(subscriptionRenewsAt: trialEnd))

        billing.setSubscription(SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .stops))
        #expect(await store.manageSubscription())

        #expect(store.planDetails == .once(subscriptionRenewsAt: nil))
        #expect(!store.isPlanPagePresented)
    }

    @Test("A purchase that closes its page shows it again while a subscription renews")
    func purchaseShowsThePageAgainAfterALock() async {
        let billing = CountingStoreKitClient()
        billing.setSubscription(SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .renews))
        billing.setNextPurchaseResult(.verified(boughtOnce))
        let store = makePaymentStore(billing)
        store.openPlanPage()
        billing.setDuringDialog { @MainActor in store.isPlanPagePresented = false }

        await store.purchasePersonal(.personalLifetime)

        #expect(store.isPlanPagePresented)
        #expect(billing.managementOpenings == 1)
    }

    @Test("A one-time purchase that opens later names the running subscription one time [control:client-late-approval]")
    func lateOneTimePurchaseNamesTheSubscriptionOneTime() async throws {
        let billing = CountingStoreKitClient()
        billing.setSubscription(SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .renews))
        billing.setVerifiedEntitlements([boughtOnce])
        let suite = "uk.co.comonad.vetro.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let firstStart = makePaymentStore(billing, defaults: defaults)
        await firstStart.refreshEntitlement()
        await firstStart.payment.renewalCheck?.value
        #expect(firstStart.isPlanPagePresented)
        #expect(billing.managementOpenings == 0)

        firstStart.isPlanPagePresented = false
        await firstStart.refreshEntitlement()
        await firstStart.payment.renewalCheck?.value
        #expect(firstStart.isPlanPagePresented)
        firstStart.closePlanPage()

        let nextStart = makePaymentStore(billing, defaults: defaults)
        await nextStart.refreshEntitlement()
        await nextStart.payment.renewalCheck?.value
        #expect(!nextStart.isPlanPagePresented)

        let nextYear = trialEnd.addingTimeInterval(365 * 86400)
        billing.setSubscription(SubscriptionRecord(endsAt: nextYear, isFreeTrial: false, renewal: .renews))
        await nextStart.refreshEntitlement()
        await nextStart.payment.renewalCheck?.value
        #expect(nextStart.isPlanPagePresented)
    }

    @Test("A late one-time purchase leaves a running pairing on the screen")
    func lateOneTimePurchaseLeavesAPairing() async {
        let billing = CountingStoreKitClient()
        billing.setSubscription(SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .renews))
        billing.setVerifiedEntitlements([boughtOnce])
        let store = makePaymentStore(billing)
        store.operationState = .pairing

        await store.refreshEntitlement()
        await store.payment.renewalCheck?.value
        #expect(!store.isPlanPagePresented)

        store.operationState = .idle
        await store.refreshEntitlement()
        await store.payment.renewalCheck?.value
        #expect(store.isPlanPagePresented)
    }

    @Test("A purchase opens the plan before the App Store lists it, and a later read keeps it open")
    func purchaseOpensThePlanBeforeTheAppStoreListsIt() async {
        let billing = CountingStoreKitClient()
        billing.setNextPurchaseResult(.verified(VerifiedEntitlement(productID: yearlyID, expirationDate: trialEnd)))
        let store = makePaymentStore(billing)
        store.openPlanPage()

        await store.purchasePersonal(.personalYearly)
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.plan == .yearly(endsAt: trialEnd))
        #expect(!store.isPlanPagePresented)

        billing.setVerifiedProductIDs([yearlyID])
        await store.refreshEntitlement()
        billing.setVerifiedEntitlements([])
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.plan == .none)
    }

    @Test("A one-time purchase that waits for approval says so in the free days")
    func waitingOneTimePurchaseSaysSoInTheFreeDays() async {
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([yearlyID])
        billing.setNextPurchaseResult(.pending)
        let store = makePaymentStore(billing)

        #expect(await store.purchasePersonal(.personalLifetime) == .pending)
        #expect(store.entitlementSnapshot.hasPendingPurchase)

        billing.setVerifiedEntitlements([boughtOnce])
        await store.refreshEntitlement()
        #expect(!store.entitlementSnapshot.hasPendingPurchase)
    }

    @Test("Two purchases that wait each stay until their own approval")
    func twoWaitingPurchasesStayUntilTheirApproval() async {
        let billing = CountingStoreKitClient()
        billing.setNextPurchaseResult(.pending)
        let store = makePaymentStore(billing)
        await store.purchasePersonal(.personalLifetime)
        await store.purchasePersonal(.personalYearly)

        billing.setVerifiedProductIDs([yearlyID])
        await store.refreshEntitlement()
        #expect(store.entitlementSnapshot.hasPendingPurchase)

        billing.setVerifiedEntitlements([boughtOnce])
        await store.refreshEntitlement()
        #expect(!store.entitlementSnapshot.hasPendingPurchase)
    }

    @Test(
        "App Lock during a purchase keeps the page and the result, but not after a closed dialog",
        arguments: [
            LockedPurchaseCase(error: StoreFailure.unverified, comesBack: true, line: StoreFailure.unverified.message),
            LockedPurchaseCase(comesBack: true),
            LockedPurchaseCase(error: StoreKitError.userCancelled, comesBack: false)
        ]
    )
    func appLockDuringAPurchaseKeepsTheResult(row: LockedPurchaseCase) async {
        let billing = CountingStoreKitClient()
        billing.setNextPurchaseResult(.pending)
        billing.setPurchaseError(row.error)
        let store = makePaymentStore(billing)
        store.openPlanPage()
        billing.setDuringDialog { @MainActor in store.isPlanPagePresented = false }

        await store.purchasePersonal(.personalYearly)

        #expect(store.isPlanPagePresented == row.comesBack)
        #expect(store.payment.purchaseMessage == row.line)
    }

    @Test("App Lock during a restore keeps the page and the result")
    func appLockDuringARestoreKeepsTheResult() async {
        let billing = CountingStoreKitClient()
        let store = makePaymentStore(billing)
        store.openPlanPage()
        billing.setDuringDialog { @MainActor in store.isPlanPagePresented = false }

        #expect(await store.restorePurchases() == .nothingFound)

        #expect(store.isPlanPagePresented)
        #expect(store.payment.restoreMessage == RestoreOutcome.nothingFound.message)
        store.closePlanPage()
        #expect(store.payment.restoreMessage == nil)
    }

    @Test("The page closes when an approval arrives in a purchase that the person cancels")
    func approvalInACancelledPurchaseClosesThePage() async {
        let billing = CountingStoreKitClient()
        let store = makePaymentStore(billing)
        store.openPlanPage()
        billing.setDuringDialog { @MainActor in
            billing.setVerifiedProductIDs([yearlyID])
            await store.refreshEntitlement()
        }

        #expect(await store.purchasePersonal(.personalYearly) == .userCancelled)
        #expect(!store.isPlanPagePresented)
    }

    @Test(
        "A purchase that fails names its cause and keeps the page, and a closed dialog says nothing",
        arguments: [
            PurchaseErrorCase(
                error: StoreKitError.networkError(URLError(.notConnectedToInternet)),
                outcome: .failed(.offline)
            ),
            PurchaseErrorCase(error: StoreKitError.userCancelled, outcome: .userCancelled)
        ]
    )
    func failedPurchaseNamesItsCause(row: PurchaseErrorCase) async {
        let billing = CountingStoreKitClient()
        billing.setPurchaseError(row.error)
        let store = makePaymentStore(billing)
        store.openPlanPage()

        #expect(await store.purchasePersonal(.personalYearly) == row.outcome)
        #expect(store.isPlanPagePresented)
    }

    @Test("A change of the subscription closes the page with no other action")
    func subscriptionChangeClosesThePage() async throws {
        let billing = CountingStoreKitClient()
        billing.setSubscription(SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .renews))
        billing.setVerifiedEntitlements([boughtOnce])
        let store = makePaymentStore(billing)
        await store.refreshEntitlement()
        await store.payment.renewalCheck?.value
        #expect(store.isPlanPagePresented)
        let following = Task { await store.followSubscription() }
        defer { following.cancel() }

        try await waitUntilMainActor { billing.hasSubscriptionListener }
        #expect(store.isPlanPagePresented)

        billing.setSubscription(SubscriptionRecord(endsAt: trialEnd, isFreeTrial: true, renewal: .stops))
        billing.sendSubscriptionChange()

        try await waitUntilMainActor { !store.isPlanPagePresented }
    }

    @Test(
        "A restore names its result, and a closed sign-in gives no text [control:client-restore-results]",
        arguments: [
            RestoreCase(hasPaid: true, outcome: .restored),
            RestoreCase(hasPaid: true, syncError: URLError(.notConnectedToInternet), outcome: .restored),
            RestoreCase(
                outcome: .nothingFound,
                line: "No purchase found. Check that this device uses the Apple Account that paid, then try again."
            ),
            RestoreCase(
                known: [boughtOnce],
                hasPaid: true,
                outcome: .nothingElse,
                line: "This Apple Account has no other purchase."
            ),
            RestoreCase(
                subscription: SubscriptionRecord(endsAt: .distantPast, isFreeTrial: false, renewal: .stops),
                outcome: .nothingElse,
                line: "This Apple Account has no other purchase."
            ),
            RestoreCase(
                known: [boughtOnce],
                hasPaid: true,
                syncError: URLError(.notConnectedToInternet),
                outcome: .failed(.offline),
                line: "No internet connection. Connect this device, then try again."
            ),
            RestoreCase(syncError: StoreKitError.userCancelled, outcome: .userCancelled),
            RestoreCase(
                syncError: StoreKitError.networkError(URLError(.notConnectedToInternet)),
                outcome: .failed(.offline),
                line: "No internet connection. Connect this device, then try again."
            )
        ]
    )
    func restoreNamesItsResult(row: RestoreCase) async {
        let billing = CountingStoreKitClient()
        billing.setSyncError(row.syncError)
        billing.setSubscription(row.subscription)
        billing.setVerifiedEntitlements(row.known)
        let store = makePaymentStore(billing)
        await store.refreshEntitlement()
        billing.setVerifiedEntitlements(row.hasPaid ? [boughtOnce] : [])

        let result = await store.restorePurchases()

        #expect(result == row.outcome)
        #expect(result.message.map { String(localized: $0) } == row.line)
    }

    @Test("The payment page opens with no result of an earlier restore [control:plan-page-old-result]")
    func planPageOpensWithNoEarlierResult() async {
        let store = makePaymentStore(CountingStoreKitClient())
        await store.refreshEntitlement()
        _ = await store.restorePurchases()
        #expect(store.payment.restoreMessage != nil)

        store.openPlanPage()

        #expect(store.isPlanPagePresented)
        #expect(store.payment.restoreMessage == nil)
    }

    private func makePaymentStore(_ billing: CountingStoreKitClient, defaults: UserDefaults? = nil) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: billing,
                currentDate: { now }
            ),
            enableBonjour: false,
            productivityConfig: ClientProductivityConfiguration(gestureGuideDefaults: defaults)
        )
    }
}
