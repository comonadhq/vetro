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
@Suite(
    "Client Tailscale Multi-Address Fallback and Disconnect-During-DNS Safety",
    .serialized,
    .timeLimit(.minutes(1))
)
struct ClientTailscaleDialTests {
    @Test("Pairing, reconnect, and check try later verified IPs, and never dial a name with no address")
    func multiAddressResolutionFallsBackAcrossVerifiedIPsWithoutSecondDNSLookup() async throws {
        let dnsCalls = Mutex(0)
        let probedHosts = Mutex<[String]>([])
        let billingClient = CountingStoreKitClient()
        let transport = try RecordingRouteTransport(
            failHosts: ["192.168.1.99": .connectionFailed("first IP unreachable")],
            incomingFrames: [makeDialTestWelcomeFrame(hostName: "Dual IP Mac")]
        )
        let store = try await makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            onProbe: { host in probedHosts.withLock { $0.append(host) } },
            dnsResolver: { host in
                guard host == "multi-ip.local" else {
                    return []
                }
                dnsCalls.withLock { $0 += 1 }
                return ["192.168.1.99", "192.168.1.44"]
            }
        )
        await store.refreshEntitlement()

        let input = ManualPairingInput(
            hostAddress: "multi-ip.local",
            portString: "54321",
            hostPublicKeyBase64URL: NoisePrivateKey().publicKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString,
            hostName: "Dual IP Mac"
        )
        let paired = try await store.pairWithManualInput(input)
        #expect(await transport.pairAttempts == [
            .init(host: "192.168.1.99", port: 54321),
            .init(host: "192.168.1.44", port: 54321)
        ])
        #expect(dnsCalls.withLock { $0 } == 1)

        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        await store.refreshEntitlement()
        try await store.connect(to: paired)
        #expect(await transport.connectAttempts == [
            .init(host: "192.168.1.99", port: 54321),
            .init(host: "192.168.1.44", port: 54321)
        ])
        #expect(dnsCalls.withLock { $0 } == 2)
        await store.disconnect(reason: "done")

        await store.runConnectionCheck(for: paired, timeoutSeconds: 2.0)
        #expect(probedHosts.withLock { $0 } == ["192.168.1.99", "192.168.1.44"])
        #expect(store.diagnosticResults.first?.status == RouteDiagnosticStatus.reachable(latencyMs: 4))
        #expect(dnsCalls.withLock { $0 } == 3)

        let unresolvable = PairedHostRecord(
            hostName: "Missing DNS Mac",
            publicKeyHex: paired.publicKeyHex,
            endpoints: ["lan://missing.local:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let noMac = ClientPairingError.transportFailed(.noMac(at: "missing.local"))
        await #expect(throws: noMac) { try await store.connect(to: unresolvable) }
        #expect(await transport.connectAttempts.count == 2)
    }

    @Test("Disconnect during Tailscale hostname DNS prevents stale socket open on single and recorded dial paths")
    func disconnectDuringTailscaleDNSPreventsSocketOpen() async throws {
        let singleGate = DialDNSGate()
        let recordedGate = DialDNSGate()
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let transport = RecordingRouteTransport()
        let store = try await makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            onProbe: { _ in },
            dnsResolver: { host in
                if host == "single-vetro.tail1a2b3.ts.net" {
                    await singleGate.enterAndWait()
                    return ["100.80.12.5"]
                }
                if host == "recorded-vetro.tail1a2b3.ts.net" {
                    await recordedGate.enterAndWait()
                    return ["100.80.12.6"]
                }
                return []
            }
        )
        await store.refreshEntitlement()

        let singleHost = PairedHostRecord(
            hostName: "Single TS Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["ts://single-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let singleRoute = try #require(singleHost.tailscaleRoute)
        let singleTask = Task { @MainActor in
            try await store.connect(
                to: singleHost,
                preferredRoute: singleRoute
            )
        }
        await singleGate.waitUntilEntered()
        await store.disconnect(reason: "user cancelled")
        await singleGate.release()
        _ = try? await singleTask.value
        #expect(await transport.connectAttempts.isEmpty)
        #expect(store.connectionState == .disconnected)
        #expect(store.operationState == .idle)

        let recordedHost = PairedHostRecord(
            hostName: "Recorded TS Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["ts://recorded-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )
        let recordedTask = Task { @MainActor in
            try await store.connect(to: recordedHost)
        }
        await recordedGate.waitUntilEntered()
        await store.disconnect(reason: "user cancelled")
        await recordedGate.release()
        _ = try? await recordedTask.value
        #expect(await transport.connectAttempts.isEmpty)
        #expect(store.connectionState == .disconnected)
        #expect(store.operationState == .idle)
    }

    @Test("Policy denial stops same-route IP retries while keeping fallback between saved routes")
    func policyDenialStopsSameRouteRetriesWhilePreservingSavedRouteFallback() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let deniedError = NetworkAdapterError.tailscalePeerDenied("login not allowed")
        let fallbackRecord = PairedHostRecord(
            hostName: "Real Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://stale.local:54321", "ts://real-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )
        let (store, transport) = try await makePolicyDenialFixture(
            deniedError: deniedError,
            fallbackRecord: fallbackRecord
        )

        let deniedInput = ManualPairingInput(
            hostAddress: "ts://denied-vetro.tail1a2b3.ts.net",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: NoisePreSharedKey.generate().base64URLString,
            hostName: "Denied Mac"
        )
        await #expect(throws: ClientPairingError.tailnetPeerDenied) {
            try await store.pairWithManualInput(deniedInput)
        }
        #expect(await transport.pairAttempts == [.init(host: "100.80.12.5", port: TailnetRoute.vetroPort)])

        let deniedRecord = PairedHostRecord(
            hostName: "Denied Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["ts://denied-vetro.tail1a2b3.ts.net"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        do {
            try await store.connect(to: deniedRecord)
            Issue.record("Expected connect to fail with tailscalePeerDenied")
        } catch {
            #expect(error as? NetworkAdapterError == deniedError)
        }
        #expect(await transport.connectAttempts == [.init(host: "100.80.12.5", port: TailnetRoute.vetroPort)])

        try await store.connect(to: fallbackRecord)
        #expect(await transport.connectAttempts == [
            .init(host: "100.80.12.5", port: TailnetRoute.vetroPort),
            .init(host: "192.168.1.99", port: 54321),
            .init(host: "100.80.12.9", port: TailnetRoute.vetroPort)
        ])
        #expect(try store.activeTransportRoute == .tailnet(TailnetRoute.parse("ts://real-vetro.tail1a2b3.ts.net")))
        await store.disconnect(reason: "done")
    }

    private func makePolicyDenialFixture(
        deniedError: NetworkAdapterError,
        fallbackRecord: PairedHostRecord
    ) async throws -> (WorkspaceStore, RecordingRouteTransport) {
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let transport = try RecordingRouteTransport(
            failHosts: [
                "100.80.12.5": deniedError,
                "fd7a:115c:a1e0::5": .connectionFailed("IPv6 unreachable"),
                "192.168.1.99": .unverifiedHandshakeRejection(.unauthorizedPeer),
                "192.168.1.100": .connectionFailed("secondary LAN unreachable")
            ],
            incomingFrames: [makeDialTestWelcomeFrame(hostName: "Real Mac")]
        )
        let store = try await makeDialTestStore(
            billingClient: billingClient,
            transport: transport,
            initialHosts: [fallbackRecord],
            onProbe: { _ in },
            dnsResolver: { host in
                switch host {
                case "denied-vetro.tail1a2b3.ts.net": ["100.80.12.5", "fd7a:115c:a1e0::5"]
                case "stale.local": ["192.168.1.99", "192.168.1.100"]
                case "real-vetro.tail1a2b3.ts.net": ["100.80.12.9"]
                default: []
                }
            }
        )
        await store.refreshEntitlement()
        return (store, transport)
    }

    private func makeDialTestStore(
        billingClient: CountingStoreKitClient,
        transport: RecordingRouteTransport,
        initialHosts: [PairedHostRecord] = [],
        onProbe: @escaping @Sendable (String) -> Void,
        dnsResolver: @escaping ConnectionCheckEngine.HostAddressResolver
    ) async throws -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        for host in initialHosts {
            try await hostStore.saveHost(host)
        }
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        return WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                onProbe(host)
                if host == "192.168.1.99" {
                    throw .connectionFailed("first IP unreachable")
                }
                return 4
            },
            hostAddressResolver: dnsResolver,
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) }
        )
    }

    @Test("LAN skip applies only on satisfied cellular while Wi-Fi Bonjour, explicit LAN, and 15s Tailscale hold")
    func initialDialSkipsLANOnlyOnSatisfiedCellularAndHonorsBonjourExplicitLANAndTimeouts() async throws {
        let fixture = try await makePathMatrixFixture()
        let (store, transport, mixedHost) = (fixture.store, fixture.transport, fixture.host)

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .other)
        try await store.connect(to: mixedHost)
        #expect(await transport.hostDials.first == .init(host: "192.168.1.148", timeout: 5.0))
        await store.disconnect(reason: "other done")
        await transport.reset()

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
        try await store.connect(to: mixedHost)
        #expect(await transport.hostDials.first?.host == "192.168.1.148")
        await store.disconnect(reason: "unsatisfied done")
        await transport.reset()

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .wifi)
        store.setDiscoveredHostsForTesting([fixture.bonjourHost])
        try await store.connect(to: mixedHost)
        #expect(await transport.bonjourDialCount == 1)
        #expect(await transport.hostDials.isEmpty)
        #expect(store.activeTransportRoute == .localNetwork(host: "Studio Mac", port: fixture.bonjourHost.port))
        await store.disconnect(reason: "wifi bonjour done")
        await transport.reset()

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
        let explicitLAN = TransportRoute.localNetwork(host: "192.168.1.148", port: 56534)
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            try await store.connect(to: mixedHost, preferredRoute: explicitLAN)
        }
        #expect(await transport.hostDials == [.init(host: "192.168.1.148", timeout: 5.0)])
        await transport.reset()

        await transport.setAcceptTailnetHost("127.0.0.1")
        try await store.connect(to: mixedHost)
        #expect(await transport.bonjourDialCount == 0)
        #expect(await transport.hostDials == [.init(host: "127.0.0.1", timeout: 15.0)])
        #expect(try store.activeTransportRoute == studioTailnetRoute())
        await store.disconnect(reason: "cellular tailscale done")
    }
}

private extension ClientTailscaleDialTests {
    struct PathMatrixFixture {
        let store: WorkspaceStore
        let transport: InitialDialPathMatrixTransport
        let host: PairedHostRecord
        let bonjourHost: DiscoveredLocalHost
    }

    func makePathMatrixFixture() async throws -> PathMatrixFixture {
        let transport = try InitialDialPathMatrixTransport(hostName: "Studio Mac")
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 1 },
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 1 },
            bonjourCheckProber: { _, _, _ throws(NetworkAdapterError) in 1 },
            hostAddressResolver: { $0 == "192.168.1.148" ? [$0] : ["100.80.12.5"] },
            tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "127.0.0.1", port: 47800) },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let hostKey = NoisePrivateKey().publicKey
        let mixedHost = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://192.168.1.148:56534", studioTailnetEndpoint, "cf://studio.example.com"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(mixedHost)
        await store.loadPairedHosts()
        let bonjourHost = DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(hostKey.hexString.prefix(16)),
            port: 56534,
            endpoint: .hostPort(host: "192.168.1.148", port: 56534)
        )
        return PathMatrixFixture(store: store, transport: transport, host: mixedHost, bonjourHost: bonjourHost)
    }
}

private actor DialDNSGate {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilEntered() async {
        if !entered {
            await withCheckedContinuation { enteredWaiter = $0 }
        }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

private func makeDialTestWelcomeFrame(hostName: String) throws -> WireFrame {
    let payload = try ControlMessage.welcome(
        WelcomePayload(
            hostName: hostName,
            displays: [DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)],
            inputEnabled: true
        )
    ).encode()
    return try WireFrame(channel: .control, payload: payload)
}

private actor InitialDialPathMatrixTransport: ClientTransportSession {
    struct HostDial: Equatable, Sendable {
        let host: String
        let timeout: TimeInterval
    }

    private let welcomeFrame: WireFrame
    private var acceptTailnetHost: String?
    private var deliveredWelcome = false
    private var closed = false
    private var receiveContinuation: CheckedContinuation<Void, Never>?
    private(set) var bonjourDialCount = 0
    private(set) var hostDials: [HostDial] = []

    init(hostName: String) throws {
        welcomeFrame = try makeDialTestWelcomeFrame(hostName: hostName)
    }

    func setAcceptTailnetHost(_ host: String?) {
        acceptTailnetHost = host
    }

    func reset() {
        bonjourDialCount = 0
        hostDials = []
        deliveredWelcome = false
        closed = false
        wakeReceiver()
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        bonjourDialCount += 1
        return "222222"
    }

    func connect(
        host: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: host, port: 0, hostPublicKey: NoisePrivateKey().publicKey, timeoutSeconds: 5.0)
    }

    func connect(
        host: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        hostDials.append(HostDial(host: host, timeout: timeoutSeconds))
        if let acceptTailnetHost, host == acceptTailnetHost {
            return "333333"
        }
        throw .requestTimedOut
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        "444444"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !deliveredWelcome, !closed {
            deliveredWelcome = true
            return welcomeFrame
        }
        if !closed {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if closed || Task.isCancelled {
                        continuation.resume()
                    } else {
                        receiveContinuation = continuation
                    }
                }
            } onCancel: {
                Task { await self.wakeReceiver() }
            }
        }
        throw .connectionClosed
    }

    private func wakeReceiver() {
        receiveContinuation?.resume()
        receiveContinuation = nil
    }

    func close() async {
        closed = true
        wakeReceiver()
    }
}
