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
        "Free blocks Tailscale dials, preserves routes, and disconnects on lapse [control:client-tailscale-tier-gate]"
    )
    func freeTierRemoteGateAndMidSessionExpiry() async throws {
        let nowState = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
        let billingClient = CountingStoreKitClient()
        let defaultDisplay = DisplayDescriptor(id: 1, name: "Studio Mac", width: 320, height: 180, scaleFactor: 2)
        let initialFrames = try [makeWelcomeFrame(hostName: "Studio Mac")]
            + TestVideoEncoderHelper.makeInitialSurfaceFrames(display: defaultDisplay)
        let transport = RecordingRouteTransport(
            failHosts: ["192.168.1.20": .connectionFailed("LAN unreachable")],
            incomingFrames: initialFrames
        )
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let mixedURI = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: ["ts://100.80.0.10:54321", "lan://192.168.1.20:54321"],
            hostName: "Studio Mac"
        ).encodeURI()

        let lanSuccessTransport = try RecordingRouteTransport(
            incomingFrames: [makeWelcomeFrame(hostName: "Studio Mac")]
        )
        let pairStore = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transportFactory: { _ in lanSuccessTransport }
        )
        await pairStore.refreshEntitlement()
        let paired = try await pairStore.pairWithQRURI(mixedURI)
        #expect(await lanSuccessTransport.pairAttempts == [.init(host: "192.168.1.20", port: 54321)])
        #expect(paired.endpoints == ["ts://100.80.0.10:54321", "lan://192.168.1.20:54321"])

        try await store.hostStore.saveHost(paired)
        await store.loadPairedHosts()
        await #expect(throws: NetworkAdapterError.self) {
            try await store.connect(to: paired)
        }
        #expect(await transport.connectAttempts == [.init(host: "192.168.1.20", port: 54321)])

        try await verifyFreeManualAndExplicitRemoteBlocks(store: store, host: paired, hostKey: hostKey, psk: psk)
        try await verifyMidSessionExpiryAndSelfBuiltUnlock(
            store: store,
            host: paired,
            transport: transport,
            billingClient: billingClient,
            setNow: { next in nowState.withLock { $0 = next } }
        )
    }

    @Test("Entitlement lapse during suspended Tailscale handshake aborts session before activation")
    func personalExpiryDuringSuspendedTailscaleHandshake() async throws {
        let nowState = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
        let billingClient = CountingStoreKitClient()
        let expiry = Date(timeIntervalSince1970: 1_700_000_060)
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        let transport = RecordingRouteTransport(holdNextConnect: true)
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()
        let host = makePairedHost(endpoints: ["ts://100.90.1.5:54321"])
        try await store.hostStore.saveHost(host)
        await store.loadPairedHosts()

        let tsRoute = try #require(host.tailscaleRoute)
        let connectTask = Task { @MainActor in
            try await store.connect(to: host, preferredRoute: tsRoute)
        }
        await transport.waitForConnectEntry()
        nowState.withLock { $0 = expiry.addingTimeInterval(1) }
        await transport.releaseHeldConnect()

        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            try await connectTask.value
        }
        #expect(store.upgradePromptReason == .remoteTransport)
        #expect(store.activeTransportRoute == nil)
        #expect(store.connectionState.isConnected == false)
        #expect(await transport.closeCount >= 1)
    }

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
            endpoints: ["lan://127.0.0.1:1", "ts://127.0.0.1:\(port)"],
            hostName: "Tailscale Studio"
        ).encodeURI()

        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let store = makeStore(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient,
            now: { Date() },
            transportFactory: { ClientQuicTransport(clientStaticKey: $0) }
        )
        await store.refreshEntitlement()

        let record = try await store.pairWithQRURI(multiRouteURI)
        #expect(record.tailscaleRoute == .tailscaleDirect(host: "127.0.0.1", port: port))
        let tsRoute = try #require(record.tailscaleRoute)

        try await store.connect(to: record, preferredRoute: tsRoute)
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(store.activeTransportRoute == tsRoute)
        await store.disconnect(reason: "done")
        #expect(store.activeTransportRoute == nil)

        try await verifyDefinitiveRejectionStopsRetry()
    }

    @Test(
        "Connection Check enforces Free gate, probes real Host, drops stale [control:client-connection-check-ui]"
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
                "ts://100.88.2.9:54321"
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
        await freeProbeStore.runConnectionCheck(for: mixedHost, timeoutSeconds: 3.0)

        #expect(probedHosts.withLock { $0 } == ["127.0.0.1"])
        #expect(freeProbeStore.diagnosticResults.count == 2)
        #expect(freeProbeStore.diagnosticResults[0].status.isReachable)
        if case .tierRestricted = freeProbeStore.diagnosticResults[1].status {
        } else {
            Issue.record("Expected Tailscale route to report tierRestricted on Free.")
        }

        try await verifyStaleConnectionCheckCancellation(hostA: mixedHost, port: port)
    }

    @Test("Legacy schemeless B02 Keychain records decode and classify routes cleanly")
    func legacySchemelessKeychainRecordsDecodeCleanly() async throws {
        let hostKey = NoisePrivateKey().publicKey
        let legacyJSON = """
        [
          {
            "hostName": "Legacy Mac",
            "publicKeyHex": "\(hostKey.hexString)",
            "endpoints": ["192.168.1.20:54321", "[fe80::24]:55100", "100.77.1.2:54321"],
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
        #expect(record.hostName == "Legacy Mac")
        #expect(record.parsedRoutes.contains(.localNetwork(host: "192.168.1.20", port: 54321)))
        #expect(record.parsedRoutes.contains(.localNetwork(host: "fe80::24", port: 55100)))
        #expect(record.tailscaleRoute == .tailscaleDirect(host: "100.77.1.2", port: 54321))
    }
}

private extension ClientTailscaleTests {
    func verifyFreeManualAndExplicitRemoteBlocks(
        store: WorkspaceStore,
        host: PairedHostRecord,
        hostKey: NoisePublicKey,
        psk: NoisePreSharedKey
    ) async throws {
        let manualIPv4 = ManualPairingInput(
            hostAddress: "100.80.12.5",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "TS IPv4 Mac"
        )
        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            _ = try await store.pairWithManualInput(manualIPv4)
        }
        #expect(store.upgradePromptReason == .remoteTransport)

        let manualIPv6 = ManualPairingInput(
            hostAddress: "fd7a:115c:a1e0::1",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "TS IPv6 Mac"
        )
        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            _ = try await store.pairWithManualInput(manualIPv6)
        }

        let tsRoute = try #require(host.tailscaleRoute)
        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            try await store.connect(to: host, preferredRoute: tsRoute)
        }
        #expect(store.upgradePromptReason == .remoteTransport)
    }

    func verifyMidSessionExpiryAndSelfBuiltUnlock(
        store: WorkspaceStore,
        host: PairedHostRecord,
        transport: RecordingRouteTransport,
        billingClient: CountingStoreKitClient,
        setNow: (Date) -> Void
    ) async throws {
        let expiry = Date(timeIntervalSince1970: 1_700_000_030)
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        await store.refreshEntitlement()

        let tsRoute = try #require(host.tailscaleRoute)
        try await store.connect(to: host, preferredRoute: tsRoute)
        try await waitUntilMainActor { store.readyInputSurfaceRevision != nil }
        #expect(store.activeTransportRoute == tsRoute)
        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])

        setNow(expiry.addingTimeInterval(1))
        billingClient.setVerifiedEntitlements([])
        await store.refreshEntitlement()
        #expect(store.connectionState == .disconnected)
        #expect(store.activeTransportRoute == nil)
        #expect(store.upgradePromptReason == .remoteTransport)
        #expect(store.pairedHosts == [host])
        let sentInputs = await transport.sentFrames.compactMap { frame -> InputEvent? in
            guard frame.channel == .input else {
                return nil
            }
            return try? SurfaceInput.decode(frame.payload).event
        }
        #expect(sentInputs.contains(.key(scancode: 0x00, isDown: false, modifiers: [])))

        let selfBuiltClient = CountingStoreKitClient()
        let selfBuiltTransport = try RecordingRouteTransport(
            incomingFrames: [makeWelcomeFrame(hostName: "Self Built Mac")]
        )
        let selfBuiltStore = makeStore(
            entitlementMode: .selfBuilt,
            billingClient: selfBuiltClient,
            now: { Date() },
            transportFactory: { _ in selfBuiltTransport }
        )
        try await selfBuiltStore.hostStore.saveHost(host)
        await selfBuiltStore.loadPairedHosts()
        try await selfBuiltStore.connect(to: host, preferredRoute: tsRoute)
        try await waitUntilMainActor { selfBuiltStore.connectionState.isConnected }
        #expect(selfBuiltClient.callCount == 0)
        await selfBuiltStore.disconnect(reason: "done")
    }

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
            endpoints: ["lan://192.168.1.10:54321", "ts://100.80.0.10:54321"],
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
            }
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
        prober: ConnectionCheckEngine.QUICRouteProber? = nil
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
            clock: { 1500 },
            transportFactory: transportFactory,
            connectionCheckProber: prober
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
