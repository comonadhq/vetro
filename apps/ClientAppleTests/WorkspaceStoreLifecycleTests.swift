import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("WorkspaceStore Connection Lifecycle and Removal Safety", .timeLimit(.minutes(1)))
struct WorkspaceStoreLifecycleTests {
    @Test("Cancelled connect unwinding does not clear a newer connection's operation state")
    func unwindingCancelledConnectDoesNotResetNewerOperationState() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let firstTransport = GatedPairingTransport(pairError: nil, pauseConnect: true, pauseWelcome: true)
        let secondTransport = GatedPairingTransport(pairError: nil, pauseConnect: true, pauseWelcome: true)
        let thirdTransport = GatedPairingTransport(pairError: nil, pauseConnect: false, pauseWelcome: true)
        let store = makeSequenceStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport, thirdTransport]
        )
        let firstHost = makeHost("First Mac", endpoints: ["lan://127.0.0.1:54321"], pairedAt: 100)
        let secondHost = makeHost("Second Mac", endpoints: ["lan://127.0.0.1:54322"], pairedAt: 200)
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)
        await store.loadPairedHosts()

        let firstConnect = Task { @MainActor in
            try? await store.connect(to: firstHost)
        }
        await firstTransport.waitUntilPairingPaused()

        await store.removeHost(firstHost)
        #expect(store.operationState == .idle)

        let secondConnect = Task { @MainActor in
            try? await store.connect(to: secondHost)
        }
        await secondTransport.waitUntilPairingPaused()
        #expect(store.operationState == .connecting)

        await firstTransport.resumePairing()
        await firstConnect.value

        #expect(store.operationState == .connecting)
        await #expect(throws: ClientPairingError.self) {
            try await store.connect(to: secondHost)
        }

        await store.disconnect(reason: "test cleanup")
        await secondTransport.resumePairing()
        await secondConnect.value
    }

    @Test("removeHost disconnects pending session and clears in-memory record even when Keychain reload fails")
    func removeHostDisconnectsAndClearsInMemoryPairingWhenReloadFails() async throws {
        let keychain = ReloadFailingKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = GatedPairingTransport(pairError: nil, pauseConnect: false, pauseWelcome: true)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        await store.loadPairedHosts()
        try await store.connect(to: record)
        #expect(store.connectionState == .connecting(hostName: "Studio Mac"))

        keychain.failReadsAfterNextWrite()
        await store.removeHost(record)

        #expect(store.pairedHosts.isEmpty)
        #expect(store.connectionState == .disconnected)
        #expect(store.activeTransport == nil)
        #expect(store.activeConnectedHostPublicKeyHex == nil)
        #expect(store.operationState == .idle)
        #expect(await transport.closed)
        #expect(store.isEffectiveInputEnabled == false)
        #expect(store.lastErrorMessage == "This device could not read your Macs. Unlock it, then open Vetro again.")
        #expect(store.supportDetail?.text.contains("simulated keychain reload error") == true)
    }

    @Test("Old transport drop while draining disconnect does not abort a new Mac connection")
    func oldTransportDropWhileDrainingDisconnectDoesNotAbortNewConnect() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let firstTransport = GatedOrderTransport(pauseFirstInput: true)
        let secondTransport = GatedOrderTransport(pauseFirstInput: false)
        let store = makeSequenceStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport]
        )
        let firstHost = makeHost("First Mac", endpoints: ["lan://127.0.0.1:54321"], pairedAt: 100)
        let secondHost = makeHost("Second Mac", endpoints: ["lan://127.0.0.1:54322"], pairedAt: 200)
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)
        await store.loadPairedHosts()

        try await store.connect(to: firstHost)
        try await waitUntilMainActor { store.readyInputSurfaceRevision != nil }

        _ = store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await firstTransport.waitUntilFirstInputPaused()

        let disconnectTask = Task { @MainActor in
            await store.disconnect(reason: "user tapped done")
        }
        try await waitUntilMainActor { store.connectionState == .disconnected }

        let secondConnect = Task { @MainActor in
            try? await store.connect(to: secondHost)
        }
        try await waitUntilMainActor { store.operationState == .connecting }

        await firstTransport.simulateTransportDrop()
        await disconnectTask.value
        await secondConnect.value

        #expect(await firstTransport.closed)
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == secondHost.publicKeyHex)
        #expect(store.operationState == .idle)
        await store.disconnect(reason: "test cleanup")
    }

    @Test("LoopbackLANHostFixture releases fixture and server after stop without retain cycles")
    func loopbackLANHostFixtureDeallocatesAfterStop() async throws {
        weak var weakFixture: LoopbackLANHostFixture?
        weak var weakServer: AnyObject?
        do {
            let fixture = try await LoopbackLANHostFixture.start(hostName: "Dealloc Check")
            weakFixture = fixture
            weakServer = fixture.server
            await fixture.server.stop()
        }
        #expect(weakFixture == nil)
        #expect(weakServer == nil)
    }

    private func makeSequenceStore(
        keychain: InMemoryClientKeychainBackend,
        hostStore: PairedHostStore,
        transports: [any ClientTransportSession],
        entitlementAdapter: StoreKitEntitlementAdapter = StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
    ) -> WorkspaceStore {
        let nextIndex = Mutex(0)
        return WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: entitlementAdapter,
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current -> Int in
                    let selected = min(current, transports.count - 1)
                    current += 1
                    return selected
                }
                return transports[index]
            },
            networkPathMonitor: nil
        )
    }

    private func makeHost(
        _ name: String,
        endpoints: [String],
        pairedAt: Int64 = 100,
        publicKeyHex: String = NoisePrivateKey().publicKey.hexString
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: publicKeyHex,
            endpoints: endpoints,
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: nil
        )
    }

    private func waitUntilMainActor(
        timeout: Duration = .seconds(3),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for lifecycle condition")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

extension WorkspaceStoreLifecycleTests {
    @Test("Closing TailnetPathTransportSession while path.use is suspended prevents opening the backend")
    func closedTailnetTransportRejectsLateDialBeforeOpeningBackend() async throws {
        let closeGate = LifecycleGate()
        let firstEndpoint = QuicDialEndpoint(host: "127.0.0.1", port: 41001)
        let secondEndpoint = QuicDialEndpoint(host: "127.0.0.1", port: 41002)
        let resolveIndex = Mutex(0)
        let scope = TailnetDialScope(
            resolve: { _ in
                let index = resolveIndex.withLock { current -> Int in
                    current += 1
                    return current
                }
                return index == 1 ? firstEndpoint : secondEndpoint
            },
            close: { endpoint in
                if endpoint == firstEndpoint {
                    await closeGate.enterAndWait()
                }
            }
        )
        guard case let .tailnet(route) = try TransportRoute.parse("ts://mac.tail752981.ts.net") else {
            Issue.record("expected tailnet route")
            return
        }
        _ = await scope.dialEndpoint(for: route)
        _ = await scope.dialEndpoint(for: route)

        let base = CountingBaseTransport()
        let session = TailnetPathTransportSession(base: base, dials: scope)
        let hostKey = NoisePrivateKey().publicKey
        _ = try await session.connect(host: firstEndpoint.host, port: firstEndpoint.port, hostPublicKey: hostKey)
        #expect(await base.connectCallCount == 1)

        let lateDial = Task {
            try await session.connect(
                host: secondEndpoint.host,
                port: secondEndpoint.port,
                hostPublicKey: hostKey,
                timeoutSeconds: 15.0
            )
        }
        await closeGate.waitUntilEntered()
        await session.close()
        await closeGate.release()

        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await lateDial.value
        }
        #expect(await base.connectCallCount == 1)
    }

    @Test("Disconnect serializes socket close before a retry dials and preserves replacement state")
    func serializedTeardownWaitsForOldSocketCloseAndPreservesReplacementState() async throws {
        let closeGate = LifecycleGate()
        let firstTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", closeGate: closeGate)
        let secondTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", priorTransport: firstTransport)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = makeSequenceStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport],
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
        )
        await store.refreshEntitlement()
        let host = makeHost("Studio Mac", endpoints: ["lan://127.0.0.1:54321", "cf://studio.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 54321))
        try await waitUntilMainActor { store.connectionState.isConnected }

        let disconnectTask = Task { @MainActor in
            await store.disconnect(reason: "cancel")
        }
        await closeGate.waitUntilEntered()

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        let retryTask = Task { @MainActor in
            try await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await secondTransport.connectCallCount == 0)

        await closeGate.release()
        await disconnectTask.value
        try await retryTask.value
        try await waitUntilMainActor { store.connectionState.isConnected }

        #expect(await firstTransport.closeCompleted)
        #expect(await secondTransport.connectCallCount == 1)
        #expect(await secondTransport.startedBeforePriorCloseCompleted == false)
        #expect(store.activeConnectedHostPublicKeyHex == host.publicKeyHex)
        #expect(store.activeTransportRoute == cfRoute)
        #expect(store.activeShortAuthenticationString == "654321")
        await store.disconnect(reason: "test cleanup")
    }

    @Test("A plan that ends during a held dial closes the dial with no error, and a new plan connects again")
    func planThatEndsDuringADialClosesTheDial() async throws {
        let dialGate = LifecycleGate()
        let closeGate = LifecycleGate()
        let firstTransport = try GatedCloseSessionTransport(
            hostName: "Studio Mac",
            dialGate: dialGate,
            closeGate: closeGate
        )
        let secondTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", priorTransport: firstTransport)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let (billingClient, adapter) = makePersonalBillingAdapter()
        let store = makeSequenceStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport],
            entitlementAdapter: adapter
        )
        await store.refreshEntitlement()
        let host = makeHost("Studio Mac", endpoints: ["lan://127.0.0.1:54321", "cf://studio.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        let firstAttempt = Task<Error?, Never> { @MainActor in
            do {
                try await store.connect(to: host, preferredRoute: cfRoute)
                return nil
            } catch {
                return error
            }
        }
        await dialGate.waitUntilEntered()
        billingClient.setVerifiedEntitlements([])
        let planEnd = Task { @MainActor in await store.refreshEntitlement() }
        await closeGate.waitUntilEntered()
        await dialGate.release()
        await closeGate.release()
        await planEnd.value

        #expect(await firstAttempt.value == nil)
        #expect(store.connectionState == .disconnected)
        #expect(store.operationState == .idle)
        #expect(store.lastErrorMessage == nil)
        #expect(store.isPlanPagePresented)

        billingClient.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        try await store.connect(to: host, preferredRoute: cfRoute)
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(!store.isPlanPagePresented)
        #expect(await secondTransport.startedBeforePriorCloseCompleted == false)
        await store.disconnect(reason: "test cleanup")
    }

    @Test("Explicit replacement while awaiting Welcome closes the pending transport and connects")
    func explicitReplacementWhileAwaitingWelcomeClosesOldTransportAndConnects() async throws {
        let firstTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", pauseWelcome: true)
        let secondTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", priorTransport: firstTransport)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = makeSequenceStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport],
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
        )
        await store.refreshEntitlement()
        let host = makeHost("Studio Mac", endpoints: ["lan://127.0.0.1:54321", "cf://studio.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 54321))
        await firstTransport.waitUntilAwaitingWelcome()
        #expect(store.operationState == .connecting)
        #expect(store.connectionState == .connecting(hostName: "Studio Mac"))

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        try await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        try await waitUntilMainActor { store.connectionState.isConnected }

        #expect(await firstTransport.closeCompleted)
        #expect(await secondTransport.connectCallCount == 1)
        #expect(await secondTransport.startedBeforePriorCloseCompleted == false)
        #expect(store.activeTransportRoute == cfRoute)
        #expect(store.operationState == .idle)
        await store.disconnect(reason: "test cleanup")
    }

    @Test("Explicit connect replacement is rejected while pairing is in progress")
    func explicitReplacementRejectsWhilePairingIsInProgress() async throws {
        let pairingTransport = GatedPairingTransport(pairError: .connectionClosed)
        let connectTransport = try GatedCloseSessionTransport(hostName: "Studio Mac")
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = makeSequenceStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [pairingTransport, connectTransport],
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
        )
        await store.refreshEntitlement()
        let hostKey = NoisePrivateKey().publicKey
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://127.0.0.1:54321"],
            hostName: "Studio Mac"
        ).encodeURI()
        let host = makeHost("Studio Mac", endpoints: ["cf://studio.example.com"], publicKeyHex: hostKey.hexString)
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        let pairTask = Task { @MainActor in
            _ = try? await store.pairWithQRURI(uri)
        }
        await pairingTransport.waitUntilPairingPaused()
        #expect(store.operationState == .pairing)

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        await #expect(throws: ClientPairingError.self) {
            try await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        }
        #expect(await connectTransport.connectCallCount == 0)
        #expect(store.operationState == .pairing)

        await pairingTransport.resumePairing()
        await pairTask.value
    }

    private func makePersonalBillingAdapter() -> (CountingStoreKitClient, StoreKitEntitlementAdapter) {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(
                productID: StoreKitProductID.personalYearly.rawValue,
                expirationDate: Date(timeIntervalSince1970: 1_900_000_000)
            )
        ])
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            currentDate: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
        return (billingClient, adapter)
    }
}

private final class ReloadFailingKeychainBackend: ClientKeychainBackend, Sendable {
    private struct State {
        var armOnNextWrite = false
        var shouldFailReads = false
    }

    private let inner = InMemoryClientKeychainBackend()
    private let state = Mutex(State())

    func failReadsAfterNextWrite() {
        state.withLock { $0.armOnNextWrite = true }
    }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        let fail = state.withLock { $0.shouldFailReads }
        if fail {
            throw .readFailed("simulated keychain reload error")
        }
        return try inner.readData(service: service, account: account)
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        try inner.writeData(data, service: service, account: account)
        state.withLock { current in
            if current.armOnNextWrite {
                current.armOnNextWrite = false
                current.shouldFailReads = true
            }
        }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        try inner.deleteData(service: service, account: account)
        state.withLock { current in
            if current.armOnNextWrite {
                current.armOnNextWrite = false
                current.shouldFailReads = true
            }
        }
    }
}
