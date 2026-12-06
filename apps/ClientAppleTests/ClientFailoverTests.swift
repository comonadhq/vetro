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
@Suite("Client Automatic Failover Ordering, Suffix Fallback, and Exhaustion", .serialized, .timeLimit(.minutes(1)))
struct ClientFailoverTests {
    @Test("Wi-Fi drop fails over LAN to Tailscale and survives Wi-Fi return [control:fo-client-lan-failover]")
    func lanLossWithSatisfiedCellularFailsOverToTailscaleAndSurvivesWiFiReturn() async throws {
        let fixture = try await makeLiveLANAndTailscaleFixture()
        defer { Task { await fixture.stop() } }
        let tsPort = try #require(fixture.tsPort)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: fixture.hostKey.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:\(fixture.lanPort)", studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await fixture.hostStore.saveHost(record)
        let monitor = ScriptedNetworkPathMonitor()
        let lanReachable = AtomicBox(true)
        let store = WorkspaceStore(
            hostStore: fixture.hostStore,
            identityStore: fixture.identityStore,
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            connectionCheckProber: { host, port, pubKey, timeout throws(NetworkAdapterError) in
                if port == fixture.lanPort, !lanReachable.get() {
                    throw .connectionFailed("Wi-Fi dropped")
                }
                let probe = ClientQuicTransport(clientStaticKey: fixture.clientKey)
                return try await probe.probe(host: host, port: port, hostPublicKey: pubKey, timeoutSeconds: timeout)
                    .latencyMs
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "127.0.0.1", port: tsPort),
            networkPathMonitor: monitor,
            failoverConfig: makeFastFailoverConfig()
        )
        await store.startDiscoveryAndLoad()
        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await store.connect(to: record, preferredRoute: .localNetwork(host: "127.0.0.1", port: fixture.lanPort))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }

        lanReachable.set(false)
        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        let tailnetRoute = try studioTailnetRoute()
        try await waitUntilFailoverCondition {
            store.connectionState.isConnected && store.activeTransportRoute == tailnetRoute
        }
        try await verifyClickAndWiFiReturn(
            store: store,
            monitor: monitor,
            lanReachable: lanReachable,
            tailnetRoute: tailnetRoute,
            fixture: fixture
        )
    }

    @Test("LAN loss with Tailscale unreachable fails over to Cloudflare Named before Quick and injects click")
    func lanLossWithTailscaleDownFailsOverToCloudflareNamedBeforeQuick() async throws {
        let fixture = try await makeLiveLANAndCloudflareFixture()
        defer { Task { await fixture.stop() } }
        let cfPort = try #require(fixture.cfPort)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: fixture.hostKey.publicKey.hexString,
            endpoints: [
                "lan://127.0.0.1:\(fixture.lanPort)",
                studioTailnetEndpoint,
                "cfq://quick-fox.trycloudflare.com",
                "cf://studio.example.com"
            ],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await fixture.hostStore.saveHost(record)
        let monitor = ScriptedNetworkPathMonitor()
        let store = WorkspaceStore(
            hostStore: fixture.hostStore,
            identityStore: fixture.identityStore,
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                throw .connectionFailed("LAN and Tailscale unavailable")
            },
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                let isQuick = if case .cloudflareQuickTunnel = route {
                    true
                } else {
                    false
                }
                return try DualWebSocketEndpoint(loopbackPort: cfPort, auth: auth, isQuickTunnel: isQuick)
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.9", port: 54321),
            networkPathMonitor: monitor,
            failoverConfig: makeFastFailoverConfig()
        )
        await store.startDiscoveryAndLoad()
        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await store.connect(to: record, preferredRoute: .localNetwork(host: "127.0.0.1", port: fixture.lanPort))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }

        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        try await waitUntilFailoverCondition {
            store.connectionState.isConnected
                && store.activeTransportRoute == .cloudflareNamedTunnel(hostname: "studio.example.com")
                && store.readyInputSurfaceRevision != nil
        }
        let click = InputEvent.pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.75)
        await store.dispatchInputEvents([click])
        try await waitUntilFailoverCondition { fixture.remoteInputs.get().contains(click) }
        await store.disconnect(reason: "done")
    }

    @Test("Failover connects over the tailnet when each packet path takes only its first sender")
    func failoverConnectsOverTheTailnetWhenEachPacketPathTakesOnlyItsFirstSender() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let paths = FirstSenderPacketPaths()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in PacketPathFailoverTransport(paths: paths, hostName: "Studio Mac") },
            connectionCheckProber: { _, port, _, _ throws(NetworkAdapterError) in
                try paths.send(from: UUID(), toPort: port)
                return 4
            },
            tailnetDialEndpoint: { _ in paths.open() },
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 1)
        )
        await store.loadPairedHosts()

        store.beginAutomaticFailover(for: record, reason: "Wi-Fi connection lost")

        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(try store.activeTransportRoute == studioTailnetRoute())
        await store.disconnect(reason: "done")
    }

    @Test("Keyframe that arrives before the failover Welcome still makes the input surface ready")
    func keyframeBeforeFailoverWelcomeMakesInputSurfaceReady() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.30:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let candidate = try ScriptedFailoverTransport(
            behaviorByTarget: ["192.168.1.30:54321": .succeed(welcomeHost: "Studio Mac")],
            inboundFrames: [TestVideoEncoderHelper.makeVideoWireFrame(surfaceRevision: 1)]
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in candidate },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 4 },
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig()
        )
        await store.loadPairedHosts()

        store.beginAutomaticFailover(for: record, reason: "dropped")
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        let surface = try makeDisplayInfo(id: 1, width: 320, height: 180)
        try await candidate.enqueueInbound(
            TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: surface, surfaceRevision: 1)
        )
        try await waitUntilFailoverCondition { store.readyInputSurfaceRevision == 1 }
        await store.disconnect(reason: "done")
    }

    @Test("Live Bonjour beats stale LAN, and a LAN hostname that resolves to a tailnet address is never dialed")
    func bonjourBeatsStaleLANAndTailnetAliasIsNeverDialed() async throws {
        let dialedTargets = AtomicBox<[String]>([])
        let bonjourAvailable = AtomicBox(true)
        let (store, record) = try await makeBonjourAliasStore(
            dialedTargets: dialedTargets,
            bonjourAvailable: bonjourAvailable
        )
        store.beginAutomaticFailover(for: record, reason: "test bonjour")
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(dialedTargets.get() == ["bonjour"])
        await store.disconnect(reason: "phase 1 done")

        bonjourAvailable.set(false)
        store.beginAutomaticFailover(for: record, reason: "test alias")
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(store.activeTransportRoute == .cloudflareNamedTunnel(hostname: "alias.example.com"))
        #expect(!dialedTargets.get().contains("100.80.12.7:54321"))
        await store.disconnect(reason: "done")
    }

    @Test("Post-probe failures try suffix routes and exhaustion waits for path [control:fo-suffix-and-exhaustion]")
    func postProbeFailuresFallBackAcrossSuffixInSameCycle() async throws {
        let cases: [(String, ScriptedFailoverTransport.ConnectBehavior)] = [
            ("timeout", .hangConnect),
            ("media-bind", .fail(.dualWebSocketMediaBindFailed("media bind rejected"))),
            ("missing-welcome", .succeedNoWelcome)
        ]
        for (label, firstFailure) in cases {
            try await assertSuffixFallbackCase(label: label, firstFailure: firstFailure)
        }
    }

    @Test("Exhausted cycles and Free remote-only stop dialing until an eligible path change resets backoff")
    func exhaustedCyclesAndFreeRemoteOnlyStopUntilPathChange() async throws {
        try await assertExhaustionAndPathChangeRecovery()
        try await assertFreeRemoteOnlyOpensZeroRemoteSockets()
    }
}

private extension ClientFailoverTests {
    func makeBonjourAliasStore(
        dialedTargets: AtomicBox<[String]>,
        bonjourAvailable: AtomicBox<Bool>
    ) async throws -> (WorkspaceStore, PairedHostRecord) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Alias Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.99:54321", "lan://alias.corp.internal:54321", "cf://alias.example.com"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: [
                        "bonjour": .succeed(welcomeHost: "Alias Mac"),
                        "192.168.1.99:54321": .succeed(welcomeHost: "Alias Mac"),
                        "100.80.12.7:54321": .succeed(welcomeHost: "Alias Mac"),
                        "cf-named": .succeed(welcomeHost: "Alias Mac")
                    ],
                    onDialTarget: { target in dialedTargets.modify { $0.append(target) } }
                )
            },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "192.168.1.99" {
                    throw .connectionFailed("Stale LAN")
                }
                return 8
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 25 },
            bonjourCheckProber: { _, _, _ throws(NetworkAdapterError) in
                guard bonjourAvailable.get() else {
                    throw .connectionFailed("Bonjour offline")
                }
                return 2
            },
            hostAddressResolver: { $0 == "alias.corp.internal" ? ["100.80.12.7"] : [] },
            networkPathMonitor: nil,
            failoverConfig: makeFastFailoverConfig(maxCycles: 2)
        )
        await store.loadPairedHosts()
        let fp = String(record.publicKeyHex.prefix(16))
        store.setDiscoveredHostsForTesting([
            DiscoveredLocalHost(
                serviceName: "Alias Mac",
                domain: "local.",
                hostPublicKeyFingerprint: fp,
                port: 54321,
                endpoint: .hostPort(host: "127.0.0.1", port: 54321)
            )
        ])
        return (store, record)
    }

    func verifyClickAndWiFiReturn(
        store: WorkspaceStore,
        monitor: ScriptedNetworkPathMonitor,
        lanReachable: AtomicBox<Bool>,
        tailnetRoute: TransportRoute,
        fixture: LiveMultiRouteHostFixture
    ) async throws {
        let remoteToken = store.activeSessionToken
        let remoteHostSessionCount = fixture.remoteSessions.get().count
        try await waitUntilFailoverCondition { store.readyInputSurfaceRevision != nil }
        let click = InputEvent.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        await store.dispatchInputEvents([click])
        try await waitUntilFailoverCondition { fixture.remoteInputs.get().contains(click) }

        lanReachable.set(true)
        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        let laterWiFiUpdate = NetworkPathSnapshot(isSatisfied: true, kind: .wifi, interfaceIdentifiers: ["en0"])
        monitor.emit(laterWiFiUpdate)
        try await waitUntilFailoverCondition { store.lastNetworkPathSnapshot == laterWiFiUpdate }

        #expect(store.connectionState.isConnected)
        #expect(store.activeSessionToken == remoteToken)
        #expect(store.activeTransportRoute == tailnetRoute)
        #expect(fixture.remoteSessions.get().count == remoteHostSessionCount)
        await store.disconnect(reason: "done")
    }

    func assertSuffixFallbackCase(
        label: String,
        firstFailure: ScriptedFailoverTransport.ConnectBehavior
    ) async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Suffix Mac \(label)",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.10:54321", studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let created = Mutex<[ScriptedFailoverTransport]>([])
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                let candidate = ScriptedFailoverTransport(
                    behaviorByTarget: [
                        "192.168.1.10:54321": firstFailure,
                        "100.80.12.5:54321": .succeed(welcomeHost: "Suffix Mac \(label)")
                    ]
                )
                created.withLock { $0.append(candidate) }
                return candidate
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 2 },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.5", port: 54321),
            networkPathMonitor: nil,
            failoverConfig: FailoverConfiguration(
                maxCycles: 1,
                baseBackoffSeconds: 0.01,
                staggerDelay: .milliseconds(5),
                probeTimeoutSeconds: 0.5,
                connectTimeoutSeconds: 0.08,
                welcomeTimeoutSeconds: 0.08
            )
        )
        await store.loadPairedHosts()
        store.beginAutomaticFailover(for: record, reason: "test \(label)")
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        #expect(try store.activeTransportRoute == studioTailnetRoute())
        let transports = created.withLock { $0 }
        #expect(transports.count == 2)
        #expect(await transports[0].closed)
        await store.disconnect(reason: "done \(label)")
    }

    func assertExhaustionAndPathChangeRecovery() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Exhaust Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.20:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let monitor = ScriptedNetworkPathMonitor()
        let sleepDurations = Mutex<[Duration]>([])
        let lanReachable = Mutex(false)
        let probeCalls = Mutex(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["192.168.1.20:54321": .succeed(welcomeHost: "Exhaust Mac")]
                )
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                probeCalls.withLock { $0 += 1 }
                guard lanReachable.withLock({ $0 }) else { throw .requestTimedOut }
                return 3
            },
            networkPathMonitor: monitor,
            failoverConfig: makeFastFailoverConfig(
                maxCycles: 3,
                baseBackoffSeconds: 1.0,
                maxBackoffSeconds: 4.0,
                staggerDelay: .milliseconds(1),
                sleeper: { duration in sleepDurations.withLock { $0.append(duration) } }
            )
        )
        await store.startDiscoveryAndLoad()
        let cellular = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
        monitor.emit(cellular)
        try await waitUntilFailoverCondition { store.lastNetworkPathSnapshot == cellular }
        store.beginAutomaticFailover(for: record, reason: "all unreachable")
        try await waitUntilFailoverCondition {
            if case .exhausted = store.failoverStatus {
                return true
            }
            return false
        }
        #expect(store.connectionState.isReconnecting == false)
        #expect(probeCalls.withLock { $0 } == 3)
        #expect(sleepDurations.withLock { $0 } == [.milliseconds(1000), .milliseconds(2000)])
        try await Task.sleep(for: .milliseconds(30))
        #expect(probeCalls.withLock { $0 } == 3)

        lanReachable.withLock { $0 = true }
        monitor.emit(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await waitUntilFailoverCondition { store.connectionState.isConnected }
        await store.disconnect(reason: "done")
    }

    func assertFreeRemoteOnlyOpensZeroRemoteSockets() async throws {
        let freeBilling = CountingStoreKitClient()
        let remoteProbes = Mutex(0)
        let remoteRecord = PairedHostRecord(
            hostName: "Remote Only Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: [studioTailnetEndpoint, "cf://remote.example.com"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let includedRecord = PairedHostRecord(
            hostName: "Included Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://192.168.1.40:54321"],
            pairedAtUnixSeconds: 500,
            lastConnectedAtUnixSeconds: nil
        )
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        try await hostStore.saveHost(includedRecord)
        try await hostStore.saveHost(remoteRecord)
        let freeStore = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: freeBilling
            ),
            enableBonjour: false,
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                remoteProbes.withLock { $0 += 1 }
                return 5
            },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                remoteProbes.withLock { $0 += 1 }
                return 5
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.80.12.9", port: 54321),
            networkPathMonitor: nil
        )
        await freeStore.startDiscoveryAndLoad()
        freeStore.beginAutomaticFailover(for: remoteRecord, reason: "free remote check")
        try await waitUntilFailoverCondition {
            if case .exhausted = freeStore.failoverStatus {
                return true
            }
            return false
        }
        #expect(remoteProbes.withLock { $0 } == 0)
        #expect(freeStore.connectionState.isReconnecting == false)
        #expect(freeStore.upgradePromptReason == .additionalHost(includedHostName: "Included Mac"))
    }
}
