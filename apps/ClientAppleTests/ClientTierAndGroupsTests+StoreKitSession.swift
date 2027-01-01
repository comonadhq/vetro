import CoreProtocol
import CryptoNoise
import Foundation
import StoreKit
import StoreKitTest
import Synchronization
import Testing
@testable import VetroClient

private final class StoreKitTestBundleLocator {}

struct PaidTimeCase: Sendable {
    let paidUntil: Double
    var isListed = false
    var isActive = false
    let endsAt: Double?
}

extension ClientTierAndGroupsTests {
    @Test(
        "stopObservingUpdates awaits in-flight transaction update exit [control:storekit-observer-teardown]"
    )
    func stopObservingUpdatesWaitsForInFlightUpdateTaskToExit() async {
        let gate = UpdateTaskStopGate()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: GatedUpdateStoreKitClient(gate: gate)
        )
        await adapter.startObservingUpdates { _ in }
        #expect(await adapter.isObservingUpdates == true)

        let stopTask = Task {
            await adapter.stopObservingUpdates()
        }
        await gate.waitUntilCancelled()
        #expect(await gate.didExit == false)
        #expect(await adapter.isObservingUpdates == true)

        await gate.allowExit()
        await stopTask.value
        #expect(await gate.didExit == true)
        #expect(await adapter.isObservingUpdates == false)
    }

    @Test(
        "A plan is open while the App Store lists it, and 60 s after its end [control:client-plan-grace]",
        arguments: [
            PaidTimeCase(paidUntil: 900, isListed: true, endsAt: 960),
            PaidTimeCase(paidUntil: 40, isListed: true, endsAt: 220),
            PaidTimeCase(paidUntil: 41, endsAt: 101),
            PaidTimeCase(paidUntil: 40, endsAt: nil),
            PaidTimeCase(paidUntil: 40, isActive: true, endsAt: 220),
            PaidTimeCase(paidUntil: 900, isActive: true, endsAt: 960),
            PaidTimeCase(paidUntil: 900, endsAt: nil)
        ]
    )
    func planIsOpenWhileTheAppStoreListsIt(row: PaidTimeCase) async {
        let client = LiveStoreKitBillingClient(currentDate: { Date(timeIntervalSince1970: 100) })
        let end = await client.openUntil(
            paidUntil: Date(timeIntervalSince1970: row.paidUntil),
            isListed: row.isListed
        ) { row.isActive }
        #expect(end?.timeIntervalSince1970 == row.endsAt)
    }

    @Test("A renewal keeps a yearly plan open, and its last paid date ends it [control:client-plan-renewal]")
    func renewalKeepsThePlanAndTheLastPaidDateEndsIt() async throws {
        try await withCleanStoreKitSession { session in
            let client = LiveStoreKitBillingClient()
            try await buyYearlyPlan(in: session, then: .cancelImmediately)
            var lastPaidDate: Date?
            try await waitForClientCondition(label: "the plan that ended") {
                lastPaidDate = await client.latestSubscription()?.endsAt
                return lastPaidDate != nil
            }
            let paidUntil = try #require(lastPaidDate)
            #expect(await hasPlan(at: paidUntil.addingTimeInterval(59)))
            #expect(await !hasPlan(at: paidUntil.addingTimeInterval(60)))
            #expect(await !hasPlan(at: .now))

            try await removeAllTransactions(of: session)
            try await buyYearlyPlan(in: session, then: .renewUntilNow)
            try await waitForClientCondition(label: "the plan that renewed") { await hasPlan(at: .now) }
            let renewed = try #require(await client.latestSubscription())
            #expect(renewed.endsAt > .now)
            #expect(!renewed.isFreeTrial)
        }
    }

    /// After 400 days, the 3 free days and the first paid year are over.
    private func buyYearlyPlan(
        in session: SKTestSession,
        then renewalBehavior: Product.PurchaseOption.SubscriptionRenewalBehavior
    ) async throws {
        let firstDay = Date.now.addingTimeInterval(-400 * 86400)
        try await session.buyProduct(
            identifier: StoreKitProductID.personalYearly.rawValue,
            options: [.purchaseDate(firstDay, renewalBehavior: renewalBehavior)]
        )
    }

    private func hasPlan(at now: Date) async -> Bool {
        await StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: LiveStoreKitBillingClient(currentDate: { now }),
            currentDate: { now }
        ).hasPlan()
    }

    @Test(
        "The store keeps a yearly plan open after each paid date, and ends it after the last one",
        .enabled(if: FullRun.isOn),
        .timeLimit(.minutes(1))
    )
    func storeKeepsThePlanAfterEachPaidDate() async throws {
        try await withCleanStoreKitSession { session in
            session.timeRate = .oneRenewalEveryTwoSeconds
            session.billingGracePeriodIsEnabled = true
            session.shouldEnterBillingRetryOnRenewal = true
            let renewalTolerance: TimeInterval = 2
            let client = LiveStoreKitBillingClient(renewalTolerance: renewalTolerance)
            let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: client)
            #expect(await adapter.purchase(productID: .personalYearly) == .unlocked)
            var paidUntil: Date?
            var closedAt: Date?
            while closedAt == nil {
                paidUntil = await client.latestSubscription()?.endsAt ?? paidUntil
                closedAt = await adapter.hasPlan() ? nil : Date()
                try await Task.sleep(for: .milliseconds(2))
            }
            let end = try #require(closedAt)
            #expect(try end.timeIntervalSince(#require(paidUntil)) >= renewalTolerance)
        }
    }

    func withCleanStoreKitSession(
        _ body: @MainActor (SKTestSession) async throws -> Void
    ) async throws {
        let session = try makeStoreKitSession()
        try await removeAllTransactions(of: session)
        try await resetStorefrontToUSA(on: session)
        session.disableDialogs = true
        session.askToBuyEnabled = false
        var bodyError: (any Error)?
        do {
            try await body(session)
        } catch {
            bodyError = error
        }
        try await removeAllTransactions(of: session)
        if let bodyError {
            try? await resetStorefrontToUSA(on: session)
            throw bodyError
        }
        try await resetStorefrontToUSA(on: session)
    }

    func setStorefront(_ countryCode: String, on session: SKTestSession) async throws {
        if await Storefront.current?.countryCode == countryCode {
            session.storefront = countryCode
            #expect(await Storefront.current?.countryCode == countryCode)
            return
        }
        try await awaitStorefrontUpdate(to: countryCode) {
            session.storefront = countryCode
        }
    }

    private func resetStorefrontToUSA(on session: SKTestSession) async throws {
        if await Storefront.current?.countryCode == "USA" {
            session.resetToDefaultState()
            session.storefront = "USA"
            #expect(await Storefront.current?.countryCode == "USA")
            return
        }
        try await awaitStorefrontUpdate(to: "USA") {
            session.resetToDefaultState()
            session.storefront = "USA"
        }
    }

    private func awaitStorefrontUpdate(
        to countryCode: String,
        applying change: @MainActor () -> Void
    ) async throws {
        let (updates, updatesContinuation) = AsyncStream.makeStream(of: String.self)
        let (ready, readyContinuation) = AsyncStream.makeStream(of: Void.self)
        let observer = Task {
            var iterator = Storefront.updates.makeAsyncIterator()
            readyContinuation.yield(())
            readyContinuation.finish()
            while let storefront = await iterator.next() {
                updatesContinuation.yield(storefront.countryCode)
                if storefront.countryCode == countryCode {
                    updatesContinuation.finish()
                    return
                }
            }
            updatesContinuation.finish()
        }
        defer {
            observer.cancel()
            updatesContinuation.finish()
        }
        for await _ in ready {}
        change()
        var matched = false
        for await updatedCode in updates where updatedCode == countryCode {
            matched = true
            break
        }
        try Task.checkCancellation()
        #expect(matched)
        #expect(await Storefront.current?.countryCode == countryCode)
    }

    private func makeStoreKitSession() throws -> SKTestSession {
        let bundle = Bundle(for: StoreKitTestBundleLocator.self)
        return try SKTestSession(contentsOf: #require(bundle.url(forResource: "Vetro", withExtension: "storekit")))
    }

    private func removeAllTransactions(of session: SKTestSession) async throws {
        try await waitForClientCondition(label: "the end of each payment of a test") {
            if !session.allTransactions().isEmpty {
                session.clearTransactions()
            }
            for product in StoreKitProductID.allCases where await Transaction.latest(for: product.rawValue) != nil {
                return false
            }
            return true
        }
    }

    func makePolicyStore(
        keychain: InMemoryClientKeychainBackend,
        hostStore: PairedHostStore,
        adapter: StoreKitEntitlementAdapter
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false
        )
    }

    func makePairedHost(name: String, endpoint: String, pairedAt: Int64) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [endpoint],
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: nil
        )
    }
}

private actor UpdateTaskStopGate {
    private var cancelled = false
    private var allowRelease = false
    private(set) var didExit = false
    private var cancelledWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func markCancelled() {
        cancelled = true
        cancelledWaiter?.resume()
        cancelledWaiter = nil
    }

    func waitUntilCancelled() async {
        if cancelled {
            return
        }
        await withCheckedContinuation { continuation in
            if cancelled {
                continuation.resume()
            } else {
                cancelledWaiter = continuation
            }
        }
    }

    func waitUntilReleaseAllowed() async {
        if allowRelease {
            return
        }
        await withCheckedContinuation { continuation in
            if allowRelease {
                continuation.resume()
            } else {
                releaseWaiter = continuation
            }
        }
    }

    func allowExit() {
        allowRelease = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func markExited() {
        didExit = true
    }
}

private struct GatedUpdateStoreKitClient: StoreKitBillingClient {
    let gate: UpdateTaskStopGate

    func loadProducts(ids _: [String]) async throws -> [StoreKitProductInfo] {
        []
    }

    func storefrontCountryCode() async -> String? {
        "USA"
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        []
    }

    func purchase(productID _: String) async throws -> StoreKitPurchaseResult {
        .userCancelled
    }

    func syncAppStore() async throws {}

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange _: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        let gate = gate
        return Task.detached {
            await withTaskCancellationHandler {
                onReady()
                await gate.waitUntilReleaseAllowed()
            } onCancel: {
                Task { await gate.markCancelled() }
            }
            await gate.markExited()
        }
    }
}
