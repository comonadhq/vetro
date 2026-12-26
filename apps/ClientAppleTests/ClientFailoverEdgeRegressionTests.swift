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
@Suite("Client Failover Deadline, Suspended Close, and Keychain Persistence Regressions", .timeLimit(.minutes(1)))
struct ClientFailoverEdgeRegressionTests {
    private final class ToggleableFailingKeychain: ClientKeychainBackend, Sendable {
        private let inner = InMemoryClientKeychainBackend()
        private let failWrites = Mutex(false)

        func setFailWrites(_ fail: Bool) {
            failWrites.withLock { $0 = fail }
        }

        func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
            try inner.readData(service: service, account: account)
        }

        func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
            if failWrites.withLock({ $0 }) {
                throw .writeFailed("Keychain locked")
            }
            try inner.writeData(data, service: service, account: account)
        }

        func deleteData(service: String, account: String) throws(ClientKeychainError) {
            try inner.deleteData(service: service, account: account)
        }
    }

    @Test("Multi-address QUIC probe shares one scheduled deadline so lower-priority route is not delayed")
    func multiAddressQuicProbeSharesSingleScheduledDeadline() async throws {
        let hostKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://multi.local:54321", studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let probedHosts = Mutex<[String]>([])
        let dialer = ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["100.80.12.9:54321": .succeed(welcomeHost: "Studio Mac")]
                )
            },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.9" {
                    return 4
                }
                try? await Task.sleep(for: .milliseconds(120))
                throw .connectionFailed("unreachable \(host)")
            },
            dualWSSCheckProber: nil,
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { host in
                host == "multi.local" ? ["192.168.1.10", "192.168.1.11", "192.168.1.12"] : [host]
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.9", port: 54321),
            cloudflareAuthProvider: { _ in .none }
        )
        let context = FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: record,
            hostKey: hostKey.publicKey,
            discoveredHosts: [],
            config: FailoverConfiguration(
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.20,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            ),
            isValid: { true },
            onAttemptingRoute: { _ in }
        )
        let startedAt = ContinuousClock.now
        let outcome = await dialer.runFailoverCycle(context: context)
        let elapsed = ContinuousClock.now - startedAt
        guard case let .connected(session) = outcome else {
            Issue.record("Expected Tailscale fallback to connect promptly, got \(outcome)")
            return
        }
        #expect(try session.route == studioTailnetRoute())
        #expect(elapsed < .milliseconds(350))
        #expect(probedHosts.withLock { $0.filter { $0.hasPrefix("192.168.1.") }.count } <= 2)
    }

    @Test("Disconnect or host switch during suspended transport close blocks stale failover")
    func invalidationDuringSuspendedCloseBlocksStaleFailover() async throws {
        try await assertSuspendedCloseInvalidation(useLANLoss: false, switchHost: false)
        try await assertSuspendedCloseInvalidation(useLANLoss: false, switchHost: true)
        try await assertSuspendedCloseInvalidation(useLANLoss: true, switchHost: false)
        try await assertSuspendedCloseInvalidation(useLANLoss: true, switchHost: true)
    }

    @Test("Failed Keychain write after Welcome settles failover failure instead of sticking in reconnecting")
    func failedKeychainWriteAfterWelcomeSettlesFailoverFailure() async throws {
        let hostRecord = makeTestHost(name: "Studio Mac", endpoints: ["lan://192.168.1.30:54321"], pairedAt: 1000)
        let keychain = ToggleableFailingKeychain()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostRecord)
        let candidate = ScriptedFailoverTransport(
            behaviorByTarget: ["192.168.1.30:54321": .succeed(welcomeHost: "Studio Mac")]
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .selfBuilt,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            transportFactory: { _ in candidate },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 4 },
            networkPathMonitor: nil,
            failoverConfig: FailoverConfiguration(
                maxCycles: 2,
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.5
            )
        )
        await store.startDiscoveryAndLoad()
        keychain.setFailWrites(true)

        store.beginAutomaticFailover(for: hostRecord)
        try await waitUntilFailoverCondition {
            if case .failed = store.connectionState {
                return true
            }
            return false
        }
        #expect(await candidate.closed)
        #expect(store.failoverStatus == .idle)
        #expect(store.endedSession?.end == .deviceDataUnavailable)
    }

    @Test("Preserved revocation before hello send stops failover instead of dialing next route")
    func preservedRevocationBeforeHelloSendStopsFailover() async throws {
        let hostKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["cf://mac.example.com", "cfq://fallback.trycloudflare.com"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let dialed = Mutex<[String]>([])
        let revokePayload = try ControlMessage.revokeSession(reason: .peerRevoked).encode()
        let revokeFrame = try WireFrame(channel: .control, payload: revokePayload)
        let dialer = ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: { _ in
                PreHelloRevokedTransport(revocationFrame: revokeFrame) { target in
                    dialed.withLock { $0.append(target) }
                }
            },
            connectionCheckProber: nil,
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 5 },
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
            cloudflareAuthProvider: { _ in .none }
        )
        let context = FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: record,
            hostKey: hostKey.publicKey,
            discoveredHosts: [],
            config: FailoverConfiguration(
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.5,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            ),
            isValid: { true },
            onAttemptingRoute: { _ in }
        )
        let outcome = await dialer.runFailoverCycle(context: context)
        guard case let .revoked(reason) = outcome else {
            Issue.record("Expected .revoked outcome, got \(outcome)")
            return
        }
        #expect(reason == .peerRevoked)
        #expect(dialed.withLock { $0 } == ["cf-named"])
    }

    @Test("Starting pairing cancels pending automatic failover and prevents later path revival")
    func startingPairingCancelsPendingAutomaticFailover() async throws {
        let oldHost = makeTestHost(name: "Old Mac", endpoints: ["lan://192.168.1.40:54321"], pairedAt: 1000)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(oldHost)
        let probeGate = FailoverStepGate()
        let probeCallsAfterPair = AtomicBox(0)
        let pairingCompleted = AtomicBox(false)
        let monitor = ScriptedNetworkPathMonitor()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .selfBuilt,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(behaviorByTarget: ["192.168.1.40:54321": .succeed(welcomeHost: "Old Mac")])
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                if pairingCompleted.get() {
                    probeCallsAfterPair.modify { $0 += 1 }
                    return 5
                }
                await probeGate.enterAndWait()
                return 5
            },
            networkPathMonitor: monitor,
            failoverConfig: FailoverConfiguration(
                maxCycles: 3,
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 1.0
            )
        )
        await store.startDiscoveryAndLoad()
        store.beginAutomaticFailover(for: oldHost)
        await probeGate.waitUntilEntered()
        let failover = try #require(store.failoverTask)
        #expect(store.failoverStatus.isReconnecting)

        let newHostKey = NoisePrivateKey()
        let qrPayload = try PairingPayload(
            hostPublicKey: newHostKey.publicKey,
            preSharedKey: .generate(),
            expiresAtUnixSeconds: Int64(Date().timeIntervalSince1970) + 300,
            endpoints: ["lan://192.168.1.99:54321"],
            hostName: "New Mac"
        )
        _ = try await store.pairWithQRURI(qrPayload.encodeURI())
        pairingCompleted.set(true)
        await probeGate.release()
        await failover.value
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))

        #expect(store.failoverStatus == .idle)
        #expect(store.connectionState == .disconnected)
        #expect(probeCallsAfterPair.get() == 0)
    }

    @Test("Transient DNS failure retries with backoff instead of exhausting automatic recovery")
    func transientDNSFailureRetriesWithBackoffInsteadOfExhausting() async throws {
        let hostRecord = makeTestHost(name: "DNS Mac", endpoints: ["lan://studio.local:54321"], pairedAt: 1000)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostRecord)
        let dnsAttempts = AtomicBox(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .selfBuilt,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["192.168.1.55:54321": .succeed(welcomeHost: "DNS Mac")]
                )
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 4 },
            hostAddressResolver: { _ in
                dnsAttempts.modify { $0 += 1 }
                return dnsAttempts.get() == 1 ? [] : ["192.168.1.55"]
            },
            networkPathMonitor: nil,
            failoverConfig: FailoverConfiguration(
                maxCycles: 3,
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.5,
                sleeper: { _ in }
            )
        )
        await store.startDiscoveryAndLoad()
        store.beginAutomaticFailover(for: hostRecord)
        try await waitUntilFailoverCondition {
            store.connectionState.isConnected
        }
        #expect(dnsAttempts.get() >= 2)
        await store.disconnect(reason: "done")
    }
}

private extension ClientFailoverEdgeRegressionTests {
    struct SuspendedCloseFixture {
        let store: WorkspaceStore
        let hostA: PairedHostRecord
        let hostB: PairedHostRecord
        let firstTransport: ScriptedFailoverTransport
        let closeGate: FailoverStepGate
        let monitor: ScriptedNetworkPathMonitor
        let probeCallsForA: AtomicBox<Int>
    }

    func makeTestHost(name: String, endpoints: [String], pairedAt: Int64) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: nil
        )
    }

    func makeSuspendedCloseFixture() async throws -> SuspendedCloseFixture {
        let hostA = makeTestHost(
            name: "Host A",
            endpoints: ["lan://192.168.1.10:54321", studioTailnetEndpoint],
            pairedAt: 1000
        )
        let hostB = makeTestHost(name: "Host B", endpoints: ["lan://192.168.1.20:54321"], pairedAt: 1001)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)

        let closeGate = FailoverStepGate()
        let firstTransport = ScriptedFailoverTransport(
            behaviorByTarget: ["192.168.1.10:54321": .succeed(welcomeHost: "Host A")],
            closeGate: closeGate
        )
        let secondTransport = ScriptedFailoverTransport(
            behaviorByTarget: ["192.168.1.20:54321": .succeed(welcomeHost: "Host B")]
        )
        let factoryCount = Mutex(0)
        let probeCallsForA = AtomicBox(0)
        let monitor = ScriptedNetworkPathMonitor()

        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .selfBuilt,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            transportFactory: { _ in
                factoryCount.withLock { $0 += 1
                    return $0 == 1 ? firstTransport : secondTransport
                }
            },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.10" || host == "100.80.12.10" {
                    probeCallsForA.modify { $0 += 1 }
                }
                return 5
            },
            networkPathMonitor: monitor,
            failoverConfig: FailoverConfiguration(
                maxCycles: 2,
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.5
            )
        )
        return SuspendedCloseFixture(
            store: store,
            hostA: hostA,
            hostB: hostB,
            firstTransport: firstTransport,
            closeGate: closeGate,
            monitor: monitor,
            probeCallsForA: probeCallsForA
        )
    }

    func assertSuspendedCloseInvalidation(useLANLoss: Bool, switchHost: Bool) async throws {
        let fixture = try await makeSuspendedCloseFixture()
        let store = fixture.store
        await store.startDiscoveryAndLoad()
        fixture.monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await store.connect(to: fixture.hostA)
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == fixture.hostA.publicKeyHex)
        let probeCallsForTheConnection = fixture.probeCallsForA.get()

        let teardown: Task<Void, Never>
        if useLANLoss {
            teardown = Task {
                await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
            }
        } else {
            teardown = try #require(store.receiveLoopTask)
            await fixture.firstTransport.triggerDrop()
        }
        await fixture.closeGate.waitUntilEntered()

        if switchHost {
            try await store.connect(to: fixture.hostB)
            try await waitUntilFailoverCondition { store.connectionState.isConnected }
        } else {
            await store.disconnect(reason: "manual disconnect")
        }
        await fixture.closeGate.release()
        await teardown.value

        #expect(fixture.probeCallsForA.get() == probeCallsForTheConnection)
        #expect(store.failoverStatus == .idle)
        if switchHost {
            #expect(store.activeConnectedHostPublicKeyHex == fixture.hostB.publicKeyHex)
            await store.disconnect(reason: "done")
        } else {
            #expect(store.connectionState == .disconnected)
        }
    }
}

private actor PreHelloRevokedTransport: ClientTransportSession {
    private var revocationFrame: WireFrame?
    private let onDial: @Sendable (String) -> Void

    init(revocationFrame: WireFrame, onDial: @escaping @Sendable (String) -> Void) {
        self.revocationFrame = revocationFrame
        self.onDial = onDial
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        onDial("bonjour")
        return "123-456"
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        onDial("\(host):\(port)")
        return "123-456"
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        let key = dualWSSEndpoint.isQuickTunnel ? "cf-quick" : "cf-named"
        onDial(key)
        return "123-456"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {
        throw .connectionClosed
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if let frame = revocationFrame {
            revocationFrame = nil
            return frame
        }
        throw .connectionClosed
    }

    func close() async {
        revocationFrame = nil
    }
}
