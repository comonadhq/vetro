import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters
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
            endpoints: ["lan://192.168.1.30:54321", studioTailnetEndpoint, "cf://studio.example.com"],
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
        #expect(String(localized: store.failoverStatus.titleText).contains("Banner Mac"))
        #expect(String(localized: store.failoverStatus.titleText).contains("LAN"))
        #expect(store.connectionState == .reconnecting(hostName: "Banner Mac"))

        monitor.emit(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        try await waitUntilFailoverCondition {
            if case .waitingForNetwork = store.failoverStatus {
                return true
            }
            return false
        }
        #expect(String(localized: store.failoverStatus.titleText).contains("Waiting for network"))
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
            endpoints: [studioTailnetEndpoint],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )
        let otherHost = PairedHostRecord(
            hostName: "Other Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.50:54321"],
            pairedAtUnixSeconds: 1000,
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
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.5", port: 54321),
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
        let staleFailover = harness.store.failoverTask

        switch trigger {
        case .disconnect:
            await harness.store.disconnect(reason: "user disconnected")
        case .removeHost:
            await harness.store.removeHost(harness.record)
        case .hostSwitch:
            try await harness.store.connect(to: harness.otherHost)
            try await waitUntilFailoverCondition { harness.store.connectionState.isConnected }
        case .faceIDLock:
            #expect(harness.lockController.enableLock())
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
        await staleFailover?.value
        try await waitUntilFailoverCondition { await harness.staleTransport.closed }
        await harness.store.failoverTask?.value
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
        let receiveLoop = try #require(store.receiveLoopTask)
        let revokePayload = try ControlMessage.revokeSession(reason: .peerRevoked).encode()
        try await activeTransport.enqueueInbound(WireFrame(channel: .control, payload: revokePayload))
        await receiveLoop.value
        #expect(store.connectionState == .disconnected)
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
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.8", port: 54321),
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 3, staggerDelay: .milliseconds(80))
        )
        await store.loadPairedHosts()
        store.beginAutomaticFailover(for: record, reason: "test \(String(describing: error))")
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
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.8", port: 54321),
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2, staggerDelay: .milliseconds(1))
        )
        await store.loadPairedHosts()
        store.beginAutomaticFailover(for: record, reason: "test Access \(String(describing: error))")
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(try store.activeTransportRoute == studioTailnetRoute())
        await store.disconnect(reason: "done")
    }
}

extension ClientFailoverInvalidationTests {
    @Test("Dual-WSS failover dialer honors one deadline at 50 ms minimum without cancelling revocation drain")
    func dualWSSMinimumConnectTimeoutDrainsAuthenticatedRevocationThroughFailoverDialer() async {
        let hostKey = NoisePrivateKey()
        let transport = MinimumTimeoutDrainTransport()
        let primary = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let (outcome, attempted) = await runDualWSSFailoverDial(
            hostKey: hostKey.publicKey,
            clientKey: NoisePrivateKey(),
            primaryPort: 41001,
            connectTimeoutSeconds: 0.05,
            transportFactory: { _ in transport }
        )
        guard case .hostWideRejected(.unauthorizedPeer) = outcome else {
            Issue.record("Expected hostWideRejected(.unauthorizedPeer), got \(outcome)")
            return
        }
        #expect(await transport.receivedTimeoutSeconds == 0.05)
        #expect(attempted == [primary])
    }

    @Test("Real Dual-WSS failover dialer stops on media-ready ACK timeout with buffered revocation")
    func dualWSSMediaAckTimeoutRevocationStopsRealFailoverDialer() async throws {
        actor HookFlag {
            private(set) var entered = false

            func mark() {
                entered = true
            }
        }
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let hookFlag = HookFlag()
        await server.setMediaReadySendHook { () async throws(NetworkAdapterError) in
            await hookFlag.mark()
            try? await arbiter.revokePeer(publicKey: clientKey.publicKey, reason: .peerRevoked)
            try? await Task.sleep(for: .seconds(3))
        }
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let primary = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let (outcome, attempted) = await runDualWSSFailoverDial(
            hostKey: hostKey.publicKey,
            clientKey: clientKey,
            primaryPort: port,
            connectTimeoutSeconds: 1.5,
            transportFactory: { LiveClientTransportSession(clientStaticKey: $0, heartbeatPolicy: .disabled) }
        )
        #expect(await hookFlag.entered)
        guard case .hostWideRejected(.unauthorizedPeer) = outcome else {
            Issue.record("Expected hostWideRejected(.unauthorizedPeer), got \(outcome)")
            return
        }
        #expect(attempted == [primary])
    }

    private func runDualWSSFailoverDial(
        hostKey: NoisePublicKey,
        clientKey: NoisePrivateKey,
        primaryPort: UInt16,
        connectTimeoutSeconds: TimeInterval,
        transportFactory: @escaping QRScannerAdapter.TransportFactory
    ) async -> (FailoverCycleOutcome, [TransportRoute]) {
        let attempted = Mutex<[TransportRoute]>([])
        let primary = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let dialer = ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: transportFactory,
            connectionCheckProber: nil,
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 5 },
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, _ throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(loopbackPort: route == primary ? primaryPort : 41002)
            },
            hostAddressResolver: { _ in [] },
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
            cloudflareAuthProvider: { _ in .none }
        )
        let context = FailoverCycleContext(
            identityKey: clientKey,
            record: PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["cf://mac.example.com", "cfq://fallback.trycloudflare.com"],
                pairedAtUnixSeconds: 100,
                lastConnectedAtUnixSeconds: 100
            ),
            hostKey: hostKey,
            discoveredHosts: [],
            config: FailoverConfiguration(connectTimeoutSeconds: connectTimeoutSeconds),
            isValid: { true },
            hostAllowance: { .personal },
            onAttemptingRoute: { route in attempted.withLock { $0.append(route) } }
        )
        let outcome = await dialer.runFailoverCycle(context: context)
        return (outcome, attempted.withLock { $0 })
    }
}
