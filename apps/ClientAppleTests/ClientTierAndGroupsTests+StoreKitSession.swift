import CoreProtocol
import CryptoNoise
import Foundation
import StoreKit
import StoreKitTest
import Synchronization
import Testing
@testable import VetroClient

private final class StoreKitTestBundleLocator {}

actor StoreKitUpdateRecorder {
    private struct Waiter {
        let id: UUID
        let predicate: @Sendable (ClientEntitlementSnapshot) -> Bool
        let continuation: CheckedContinuation<ClientEntitlementSnapshot, any Error>
    }

    private var snapshots: [ClientEntitlementSnapshot] = []
    private var waiters: [Waiter] = []

    func record(_ snapshot: ClientEntitlementSnapshot) {
        if let index = waiters.firstIndex(where: { $0.predicate(snapshot) }) {
            let matched = waiters.remove(at: index)
            matched.continuation.resume(returning: snapshot)
            return
        }
        snapshots.append(snapshot)
    }

    func waitForSnapshot(
        matching predicate: @escaping @Sendable (ClientEntitlementSnapshot) -> Bool
    ) async throws -> ClientEntitlementSnapshot {
        if let index = snapshots.firstIndex(where: predicate) {
            let matched = snapshots[index]
            snapshots.removeSubrange(...index)
            return matched
        }
        try Task.checkCancellation()
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let index = snapshots.firstIndex(where: predicate) {
                    let matched = snapshots[index]
                    snapshots.removeSubrange(...index)
                    continuation.resume(returning: matched)
                } else if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: waiterID, predicate: predicate, continuation: continuation))
                }
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterID)
            }
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }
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

        let stopTask = Task {
            await adapter.stopObservingUpdates()
            await gate.markStopReturned()
        }
        await gate.waitUntilCancelled()
        await Task.yield()
        #expect(await gate.didExit == false)
        #expect(await gate.didStopReturn == false)

        await gate.allowExit()
        await stopTask.value
        #expect(await gate.didExit == true)
        #expect(await gate.exitedBeforeStopReturned == true)
    }

    func withCleanStoreKitSession(
        _ body: @MainActor (SKTestSession) async throws -> Void
    ) async throws {
        let session = try makeCleanStoreKitSession()
        try await waitForStorefront(countryCode: "USA")
        var bodyError: (any Error)?
        do {
            try await body(session)
        } catch {
            bodyError = error
        }
        session.clearTransactions()
        session.resetToDefaultState()
        session.storefront = "USA"
        if let bodyError {
            try? await waitForStorefront(countryCode: "USA")
            throw bodyError
        }
        try await waitForStorefront(countryCode: "USA")
    }

    func setStorefront(_ countryCode: String, on session: SKTestSession) async throws {
        session.storefront = countryCode
        try await waitForStorefront(countryCode: countryCode)
    }

    func waitForStorefront(countryCode: String) async throws {
        while await Storefront.current?.countryCode != countryCode {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeCleanStoreKitSession() throws -> SKTestSession {
        let bundle = Bundle(for: StoreKitTestBundleLocator.self)
        let storeKitURL = try #require(bundle.url(forResource: "Vetro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: storeKitURL)
        session.resetToDefaultState()
        session.clearTransactions()
        session.storefront = "USA"
        session.disableDialogs = true
        session.askToBuyEnabled = false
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
    private(set) var didStopReturn = false
    private(set) var exitedBeforeStopReturned = false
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

    func markStopReturned() {
        didStopReturn = true
        exitedBeforeStopReturned = didExit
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
