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
@Suite("Client Tailscale Routes, Connection Check, and Remote Gating", .serialized, .timeLimit(.minutes(1)))
struct ClientTailscaleTests {
    @Test(
        "Personal pairs via ts:// fallback, reconnects on preferredRoute [control:client-tailscale-quic]"
    )
    func personalTailscaleQuicPairReconnectAndRouteFallback() async throws {
        let fixture = try await LoopbackLANHostFixture.start(hostName: "Tailscale Studio")
        let server = fixture.server
        defer { Task { await server.stop() } }
        let port = fixture.port
        let hostPublicKey = await server.hostStaticKey.publicKey
        let ticket = await server.beginPairing(mode: .qrCode)

        let multiRouteURI = try PairingPayload(
            hostPublicKey: hostPublicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: ["lan://127.0.0.1:1", studioTailnetEndpoint],
            hostName: "Tailscale Studio"
        ).encodeURI()

        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date() },
            transportFactory: { ClientQuicTransport(clientStaticKey: $0) },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "127.0.0.1", port: port)
        )
        await store.refreshEntitlement()

        let record = try await store.pairWithQRURI(multiRouteURI)
        #expect(try record.tailscaleRoute == studioTailnetRoute())
        let tsRoute = try #require(record.tailscaleRoute)

        try await store.connect(to: record, preferredRoute: tsRoute)
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(store.activeTransportRoute == tsRoute)
        await store.disconnect(reason: "done")
        #expect(store.activeTransportRoute == nil)

        try await verifyDefinitiveRejectionStopsRetry()
    }

    @Test(
        "Connection Check gates a Free extra Host, probes real Host, drops stale [control:client-connection-check-ui]"
    )
    func connectionCheckFreeGateRealProbesAndStaleCancellation() async throws {
        let fixture = try await LoopbackLANHostFixture.start(hostName: "Check Mac")
        let server = fixture.server
        defer { Task { await server.stop() } }
        let port = fixture.port

        let probedHosts = Mutex<[String]>([])
        let billingClient = CountingStoreKitClient()
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date() },
            transportFactory: { ClientQuicTransport(clientStaticKey: $0) }
        )
        await store.refreshEntitlement()
        let paired = try await store.pairWithQRURI(fixture.pairingURI)
        let clientKey = try store.identityStore.loadOrCreateStaticKey().key
        let mixedHost = PairedHostRecord(
            hostName: paired.hostName,
            publicKeyHex: paired.publicKeyHex,
            endpoints: [
                "lan://127.0.0.1:\(port)",
                studioTailnetEndpoint
            ],
            pairedAtUnixSeconds: paired.pairedAtUnixSeconds,
            lastConnectedAtUnixSeconds: paired.lastConnectedAtUnixSeconds,
            groupID: paired.groupID
        )

        let freeProbeStore = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date() },
            transportFactory: { ClientQuicTransport(clientStaticKey: $0) },
            prober: { host, probePort, key, timeout throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                let transport = ClientQuicTransport(clientStaticKey: clientKey)
                return try await transport.probe(
                    host: host,
                    port: probePort,
                    hostPublicKey: key,
                    timeoutSeconds: timeout
                ).latencyMs
            }
        )
        await freeProbeStore.refreshEntitlement()
        let includedHost = makePairedHost(name: "Included Mac", endpoints: ["lan://10.0.0.9:1"])
        try await freeProbeStore.hostStore.saveHost(includedHost)
        await freeProbeStore.loadPairedHosts()
        await freeProbeStore.runConnectionCheck(for: mixedHost, timeoutSeconds: 3.0)

        #expect(probedHosts.withLock { $0 } == ["127.0.0.1"])
        #expect(freeProbeStore.diagnosticResults.count == 2)
        #expect(freeProbeStore.diagnosticResults[0].status.isReachable)
        let extraHostDenied = ConnectionCheckEngine.tierRestrictedStatus(for: .extraHost)
        #expect(freeProbeStore.diagnosticResults[1].status == extraHostDenied)

        try await verifyStaleConnectionCheckCancellation(hostA: mixedHost, port: port)
    }

    @Test("A record saved in the old format loads with its LAN routes and drops its old ts:// address route")
    func legacyKeychainRecordKeepsLANRoutes() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let legacyJSON = """
        [
          {
            "hostName": "Legacy Mac",
            "publicKeyHex": "\(hostKey.hexString)",
            "endpoints": ["192.168.1.20:54321", "[fe80::24]:55100", "ts://100.77.1.2:54321"],
            "pairedAtUnixSeconds": 1000,
            "lastConnectedAtUnixSeconds": 1500
          }
        ]
        """
        let backend = InMemoryClientKeychainBackend()
        try backend.writeData(
            Data(legacyJSON.utf8),
            service: PairedHostStore.defaultService,
            account: PairedHostStore.defaultAccount
        )
        let hostStore = PairedHostStore(backend: backend)
        let loaded = try await hostStore.loadHosts()
        let record = try #require(loaded.first)
        #expect(loaded.count == 1)
        #expect(record.hostName == "Legacy Mac")
        #expect(record.parsedRoutes == [
            .localNetwork(host: "192.168.1.20", port: 54321),
            .localNetwork(host: "fe80::24", port: 55100)
        ])
        #expect(record.stableNodeID == nil)
        #expect(record.signerLoginName == nil)
    }
}

extension ClientTailscaleTests {
    func verifyDefinitiveRejectionStopsRetry() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let transport = RecordingRouteTransport(
            failHosts: ["192.168.1.10": .manualVerificationDenied]
        )
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date() },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.10:54321", studioTailnetEndpoint],
            hostName: "Rejected Mac"
        ).encodeURI()
        await #expect(throws: ClientPairingError.self) {
            _ = try await store.pairWithQRURI(uri)
        }
        #expect(await transport.pairAttempts.count == 1)
    }

    func verifyStaleConnectionCheckCancellation(hostA: PairedHostRecord, port: UInt16) async throws {
        let hostB = makePairedHost(name: "Fast Mac", endpoints: ["lan://127.0.0.1:\(port)"])
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let slowStore = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date() },
            transportFactory: { ClientQuicTransport(clientStaticKey: $0) },
            prober: { host, _, _, _ throws(NetworkAdapterError) in
                if host == "100.88.2.9" {
                    try? await Task.sleep(for: .milliseconds(300))
                    return 99
                }
                return 4
            },
            tailnetDialEndpoint: fixedTailnetDialEndpoint(host: "100.88.2.9", port: 54321)
        )
        await slowStore.refreshEntitlement()

        let slowTask = Task { @MainActor in
            await slowStore.runConnectionCheck(for: hostA, timeoutSeconds: 2.0)
        }
        try await Task.sleep(for: .milliseconds(25))
        await slowStore.runConnectionCheck(for: hostB, timeoutSeconds: 2.0)
        await slowTask.value

        #expect(slowStore.diagnosticHost?.publicKeyHex == hostB.publicKeyHex)
        #expect(slowStore.diagnosticResults.count == 1)
        #expect(slowStore.diagnosticResults.first?.status == .reachable(latencyMs: 4))
    }

    func makeStore(
        entitlementMode: EntitlementMode,
        billingClient: CountingStoreKitClient,
        now: @escaping @Sendable () -> Date,
        transportFactory: @escaping QRScannerAdapter.TransportFactory,
        prober: ConnectionCheckEngine.QUICRouteProber? = nil,
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = fixedTailnetDialEndpoint(
            host: "100.80.0.10",
            port: 54321
        ),
        tailnetSettings: ClientTailnetSettings = ClientTailnetSettings(),
        clock: @escaping @Sendable () -> Int64 = { 1500 }
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: entitlementMode,
            billingClient: billingClient,
            currentDate: now
        )
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: clock,
            transportFactory: transportFactory,
            connectionCheckProber: prober,
            tailnetDialEndpoint: tailnetDialEndpoint,
            tailnetSettings: tailnetSettings
        )
    }

    func makePairedHost(
        name: String = "Remote Mac",
        endpoints: [String]
    ) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
    }

    func makeWelcomeFrame(hostName: String) throws -> WireFrame {
        let payload = try ControlMessage.welcome(
            protocolVersion: ControlMessage.currentProtocolVersion,
            hostName: hostName,
            displays: [DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)],
            inputEnabled: true
        ).encode()
        return try WireFrame(channel: .control, payload: payload)
    }

    func waitUntilMainActor(
        timeout: Duration = .seconds(5),
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for WorkspaceStore condition.")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
