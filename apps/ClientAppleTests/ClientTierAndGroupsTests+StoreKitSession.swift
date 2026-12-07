import CoreProtocol
import CryptoNoise
import Foundation
import StoreKit
import StoreKitTest
import Synchronization
import Testing
@testable import VetroClient

private final class StoreKitTestBundleLocator {}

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

    func withCleanStoreKitSession(
        _ body: @MainActor (SKTestSession) async throws -> Void
    ) async throws {
        let session = try makeCleanStoreKitSession()
        try await resetStorefrontToUSA(on: session)
        session.disableDialogs = true
        session.askToBuyEnabled = false
        var bodyError: (any Error)?
        do {
            try await body(session)
        } catch {
            bodyError = error
        }
        if !session.allTransactions().isEmpty {
            session.clearTransactions()
        }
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

    private func makeCleanStoreKitSession() throws -> SKTestSession {
        let bundle = Bundle(for: StoreKitTestBundleLocator.self)
        let storeKitURL = try #require(bundle.url(forResource: "Vetro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: storeKitURL)
        if !session.allTransactions().isEmpty {
            session.clearTransactions()
        }
        return session
    }

    func makeClockedTierStore(
        keychain: InMemoryClientKeychainBackend,
        adapter: StoreKitEntitlementAdapter,
        transports: [GatedOrderTransport]
    ) -> WorkspaceStore {
        let transportIndex = Mutex<Int>(0)
        let nowSeconds = Mutex<Int64>(1000)
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: {
                nowSeconds.withLock { current -> Int64 in
                    current += 10
                    return current
                }
            },
            transportFactory: { _ in
                let idx = transportIndex.withLock { current -> Int in
                    current += 1
                    return current
                }
                return idx == 1 ? transports[0] : transports[1]
            }
        )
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

    func makePairingURI(hostKey: NoisePublicKey, name: String) throws -> String {
        try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://127.0.0.1:54321"],
            hostName: name
        ).encodeURI()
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
