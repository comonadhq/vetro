import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Failover Invalidation, Revocation, Precedence, and Banner", .serialized, .timeLimit(.minutes(1)))
struct ClientFailoverInvalidationTests {
    enum InvalidationTrigger: CaseIterable {
        case disconnect
        case removeHost
        case hostSwitch
        case faceIDLock
        case entitlementDowngrade
        case pathReset
    }

    @Test("Invalidation closes stale candidates without installing backend [control:fo-invalidation-and-precedence]")
    func invalidationAtPreDialAndPreActivationClosesStaleCandidates() async throws {
        for trigger in InvalidationTrigger.allCases {
            try await assertInvalidation(trigger: trigger, pauseAtWelcome: false)
            try await assertInvalidation(trigger: trigger, pauseAtWelcome: true)
        }
    }

    @Test(
        "Revoke does 0 reconnects, unauthorizedPeer and hostBusy stop all routes, Access 401/403 is route-scoped"
    )
    func revocationHostBusyAndAccessPrecedence() async throws {
        let hostKey = NoisePrivateKey()
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Precedence Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://192.168.1.30:54321", "ts://100.80.12.8:54321", "cf://studio.example.com"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        try await assertDeliveredRevokeSessionDoesZeroReconnects(record: record, keychain: keychain)
        try await assertHostWideRejectionStopsAllRoutes(error: .unauthorizedPeer, record: record)
        try await assertHostWideRejectionStopsAllRoutes(error: .hostBusy, record: record)
        try await assertCloudflareAccessErrorFailsOnlyCloudflare(
            error: .cloudflareAccessUnauthorized("missing jwt"),
            record: record
        )
        try await assertCloudflareAccessErrorFailsOnlyCloudflare(
            error: .cloudflareAccessForbidden("denied email"),
            record: record
        )
    }

    @Test("Failover status banner reflects reconnecting, waiting-for-network, exhausted, and cancel")
    func failoverStatusBannerTransitionsAndCancel() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Banner Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.40:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let monitor = ScriptedNetworkPathMonitor()
        let pauseGate = FailoverStepGate()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["192.168.1.40:54321": .pauseConnect(gate: pauseGate, welcomeHost: "Banner Mac")]
                )
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 3 },
            networkPathMonitor: monitor,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2, staggerDelay: .milliseconds(1))
        )
        await store.startDiscoveryAndLoad()
        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        store.beginAutomaticFailover(for: record, reason: "dropped")

        await pauseGate.waitUntilEntered()
        #expect(store.failoverStatus.isReconnecting)
        #expect(store.failoverStatus.titleText.contains("Banner Mac"))
        #expect(store.failoverStatus.titleText.contains("LAN"))
        #expect(store.connectionState == .reconnecting(hostName: "Banner Mac"))

        monitor.emit(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        try await waitUntilFailoverCondition {
            if case .waitingForNetwork = store.failoverStatus {
                return true
            }
            return false
        }
        #expect(store.failoverStatus.titleText.contains("Waiting for network"))
        #expect(store.connectionState == .disconnected)

        store.cancelFailover()
        await pauseGate.release()
        #expect(store.failoverStatus == .idle)
        #expect(store.failoverStatus.isVisibleBanner == false)
    }
}

private extension ClientFailoverInvalidationTests {
    struct InvalidationHarness {
        let store: WorkspaceStore
        let record: PairedHostRecord
        let otherHost: PairedHostRecord
        let gate: FailoverStepGate
        let staleTransport: ScriptedFailoverTransport
        let billingClient: CountingStoreKitClient
        let lockController: FaceIDLockController
        let monitor: ScriptedNetworkPathMonitor
    }

    func makeInvalidationRecords() -> (PairedHostRecord, PairedHostRecord) {
        let record = PairedHostRecord(
            hostName: "Stale Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["ts://100.80.12.5:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let otherHost = PairedHostRecord(
            hostName: "Other Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.50:54321"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )
        return (record, otherHost)
    }

    func makeInvalidationHarness(pauseAtWelcome: Bool) async throws -> InvalidationHarness {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalLifetime.rawValue, expirationDate: nil)
        ])
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let (record, otherHost) = makeInvalidationRecords()
        try await hostStore.saveHost(record)
        try await hostStore.saveHost(otherHost)
        let gate = FailoverStepGate()
        let (staleTransport, transports) = makeInvalidationTransports(pauseAtWelcome: pauseAtWelcome, gate: gate)
        let index = AtomicBox(0)
        let lockController = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let monitor = ScriptedNetworkPathMonitor()
        let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: billingClient)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: adapter,
            faceIDLockController: lockController,
            enableBonjour: false,
            transportFactory: { _ in
                let i = index.get()
                index.set(i + 1)
                return transports[min(i, transports.count - 1)]
            },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                if index.get() > 0, host == "100.80.12.5" {
                    throw .connectionFailed("blocked after reset")
                }
                return 3
            },
            networkPathMonitor: monitor,
            failoverConfig: makeFastFailoverConfig(maxCycles: 1, staggerDelay: .milliseconds(1))
        )
        return InvalidationHarness(
            store: store,
            record: record,
            otherHost: otherHost,
            gate: gate,
            staleTransport: staleTransport,
            billingClient: billingClient,
            lockController: lockController,
            monitor: monitor
        )
    }

    func makeInvalidationTransports(
        pauseAtWelcome: Bool,
        gate: FailoverStepGate
    ) -> (ScriptedFailoverTransport, [ScriptedFailoverTransport]) {
        let staleTransport = ScriptedFailoverTransport(
            behaviorByTarget: [
                "100.80.12.5:54321": pauseAtWelcome
                    ? .succeed(welcomeHost: "Stale Mac", pauseWelcomeGate: gate)
                    : .pauseConnect(gate: gate, welcomeHost: "Stale Mac"),
                "192.168.1.50:54321": .succeed(welcomeHost: "Other Mac")
            ]
        )
        let replacementTransport = ScriptedFailoverTransport(
            behaviorByTarget: [
                "100.80.12.5:54321": .fail(.connectionFailed("offline after reset")),
                "192.168.1.50:54321": .succeed(welcomeHost: "Other Mac")
            ]
        )
        return (staleTransport, [staleTransport, replacementTransport])
    }

    func assertInvalidation(trigger: InvalidationTrigger, pauseAtWelcome: Bool) async throws {
        let harness = try await makeInvalidationHarness(pauseAtWelcome: pauseAtWelcome)
        await harness.store.startDiscoveryAndLoad()
        harness.monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        harness.store.beginAutomaticFailover(for: harness.record, reason: "invalidation check")
        await harness.gate.waitUntilEntered()

        switch trigger {
        case .disconnect:
            await harness.store.disconnect(reason: "user disconnected")
        case .removeHost:
            await harness.store.removeHost(harness.record)
        case .hostSwitch:
            try await harness.store.connect(to: harness.otherHost)
            try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }
        case .faceIDLock:
            #expect(harness.lockController.setLockEnabled(true))
            await harness.store.handleScenePhaseChange(.background)
        case .entitlementDowngrade:
            harness.billingClient.setVerifiedEntitlements([])
            await harness.store.refreshEntitlement()
        case .pathReset:
            harness.monitor.emit(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
            try await waitUntilFailoverCondition {
                if case .waitingForNetwork = harness.store.failoverStatus {
                    return true
                }
                return false
            }
        }

        await harness.gate.release()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await harness.staleTransport.closed)
        if trigger == .hostSwitch {
            #expect(harness.store.activeConnectedHostPublicKeyHex == harness.otherHost.publicKeyHex)
            await harness.store.disconnect(reason: "cleanup")
        } else {
            #expect(harness.store.connectionState.isConnected == false)
            #expect(harness.store.activeTransport == nil)
        }
    }

    func assertDeliveredRevokeSessionDoesZeroReconnects(
        record: PairedHostRecord,
        keychain: InMemoryClientKeychainBackend
    ) async throws {
        let activeTransport = ScriptedFailoverTransport(
            behaviorByTarget: ["192.168.1.30:54321": .succeed(welcomeHost: "Precedence Mac")]
        )
        let probeCount = Mutex(0)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in activeTransport },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                probeCount.withLock { $0 += 1 }
                return 5
            },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        try await store.connect(to: record, preferredRoute: .localNetwork(host: "192.168.1.30", port: 54321))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        let revokePayload = try ControlMessage.revokeSession(reason: "Peer revoked").encode()
        try await activeTransport.enqueueInbound(WireFrame(channel: .control, payload: revokePayload))
        try await waitUntilFailoverCondition { store.connectionState == .disconnected }
        try await Task.sleep(for: .milliseconds(50))
        #expect(probeCount.withLock { $0 } == 0)
        #expect(store.failoverStatus == .idle)
    }

    func assertHostWideRejectionStopsAllRoutes(
        error: NetworkAdapterError,
        record: PairedHostRecord
    ) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(record)
        let dialedLowerPriority = Mutex(false)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.30" {
                    throw error
                }
                dialedLowerPriority.withLock { $0 = true }
                return 5
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                dialedLowerPriority.withLock { $0 = true }
                return 5
            },
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 3, staggerDelay: .milliseconds(80))
        )
        await store.loadPairedHosts()
        store.beginAutomaticFailover(for: record, reason: "test \(error)")
        try await waitUntilFailoverCondition {
            if case .failed = store.connectionState {
                return true
            }
            return false
        }
        #expect(store.failoverStatus == .idle)
        #expect(dialedLowerPriority.withLock { $0 } == false)
    }

    func assertCloudflareAccessErrorFailsOnlyCloudflare(
        error: NetworkAdapterError,
        record: PairedHostRecord
    ) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["100.80.12.8:54321": .succeed(welcomeHost: "Precedence Mac")]
                )
            },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.30" {
                    throw .connectionFailed("LAN offline")
                }
                try? await Task.sleep(for: .milliseconds(40))
                return 6
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw error },
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2, staggerDelay: .milliseconds(1))
        )
        await store.loadPairedHosts()
        store.beginAutomaticFailover(for: record, reason: "test Access \(error)")
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(store.activeTransportRoute == .tailscaleDirect(host: "100.80.12.8", port: 54321))
        await store.disconnect(reason: "done")
    }
}
