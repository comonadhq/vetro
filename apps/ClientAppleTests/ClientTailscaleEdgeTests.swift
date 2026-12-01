import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite(
    "Client Tailscale Destination Classification, Live Tier Checks, and Fallback",
    .serialized,
    .timeLimit(.minutes(1))
)
struct ClientTailscaleEdgeTests {
    @Test("Tailscale destinations labeled lan:// or resolved via DNS are gated on Free and disconnect on expiry")
    func lanLabeledAndResolvedHostnameTailscaleDestinationsAreGated() async throws {
        let lanCGNAT = try QRScannerAdapter.parseTransportRoute("lan://100.80.12.5:54321")
        #expect(lanCGNAT == .tailscaleDirect(host: "100.80.12.5", port: 54321))
        let lanULA = try QRScannerAdapter.parseTransportRoute("lan://[fd7a:115c:a1e0::7]:54321")
        #expect(lanULA == .tailscaleDirect(host: "fd7a:115c:a1e0::7", port: 54321))
        let magicDNS = try QRScannerAdapter.parseTransportRoute("lan://studio.tailnet.ts.net:54321")
        #expect(magicDNS == .tailscaleDirect(host: "studio.tailnet.ts.net", port: 54321))

        let billingClient = CountingStoreKitClient()
        let transport = try RecordingRouteTransport(
            incomingFrames: [makeEdgeWelcomeFrame(hostName: "Aliased Mac")]
        )
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: billingClient
        )
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport }
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let spoofedQR = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://100.80.12.5:54321"],
            hostName: "Spoofed LAN Mac"
        ).encodeURI()
        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            _ = try await store.pairWithQRURI(spoofedQR)
        }
        #expect(await transport.pairAttempts.isEmpty)
        #expect(store.upgradePromptReason == .remoteTransport)

        try await verifyResolvedHostnameTailscaleGateAndExpiry()
    }

    @Test("Personal expiry during LAN attempt blocks subsequent Tailscale dial in reconnect, pairing, and check")
    func personalExpiryDuringLANBlocksSubsequentTailscaleAttempt() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let expiry = Date(timeIntervalSince1970: 1_700_000_060)
        let nowState = Mutex(start)
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        let transport = RecordingRouteTransport(
            failHosts: ["192.168.1.20": .connectionFailed("LAN unreachable")],
            onAttemptHost: { host in
                if host == "192.168.1.20" {
                    nowState.withLock { $0 = expiry.addingTimeInterval(1) }
                }
            }
        )
        let probedHosts = Mutex<[String]>([])
        let store = makeAliasStore(
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transport: transport,
            onProbe: { host in
                probedHosts.withLock { $0.append(host) }
                if host == "192.168.1.20" {
                    nowState.withLock { $0 = expiry.addingTimeInterval(1) }
                }
            }
        )

        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let mixedEndpoints = ["lan://192.168.1.20:54321", "ts://100.80.12.5:54321"]
        let mixedHost = PairedHostRecord(
            hostName: "Expiry Race Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: mixedEndpoints,
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )

        await store.refreshEntitlement()
        await #expect(throws: (any Error).self) { try await store.connect(to: mixedHost) }
        #expect(await transport.connectAttempts == [.init(host: "192.168.1.20", port: 54321)])

        nowState.withLock { $0 = start }
        await store.refreshEntitlement()
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2000,
            endpoints: mixedEndpoints,
            hostName: "Expiry Race Mac"
        ).encodeURI()
        await #expect(throws: ClientPairingError.self) { _ = try await store.pairWithQRURI(uri) }
        #expect(await transport.pairAttempts == [.init(host: "192.168.1.20", port: 54321)])

        nowState.withLock { $0 = start }
        await store.refreshEntitlement()
        await store.runConnectionCheck(for: mixedHost, timeoutSeconds: 1.0)
        #expect(probedHosts.withLock { $0 } == ["192.168.1.20"])
        guard case .tierRestricted = store.diagnosticResults.last?.status else {
            Issue.record("Expected Tailscale check result tierRestricted after expiry during LAN probe")
            return
        }
    }

    @Test("Stale LAN pointing to another Vetro Host falls back to Tailscale on pair and reconnect")
    func staleLANDifferentHostFallsBackToRealTailscaleHost() async throws {
        let wrongHostFixture = try await LoopbackLANHostFixture.start(hostName: "Other Mac on Coffee Wi-Fi")
        let realHostFixture = try await LoopbackLANHostFixture.start(hostName: "My Real Mac")
        let wrongServer = wrongHostFixture.server
        let realServer = realHostFixture.server
        defer {
            Task {
                await wrongServer.stop()
                await realServer.stop()
            }
        }
        let realKey = await realServer.hostStaticKey.publicKey
        let ticket = await realServer.beginPairing(mode: .qrCode)
        let uri = try PairingPayload(
            hostPublicKey: realKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: ticket.expiresAtUnixSeconds,
            endpoints: [
                "lan://127.0.0.1:\(wrongHostFixture.port)",
                "ts://127.0.0.1:\(realHostFixture.port)"
            ],
            hostName: "My Real Mac"
        ).encodeURI()

        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedProductIDs([StoreKitProductID.personalLifetime.rawValue])
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: billingClient)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: { Int64(Date().timeIntervalSince1970) },
            transportFactory: { ClientQuicTransport(clientStaticKey: $0) }
        )
        await store.refreshEntitlement()

        let paired = try await store.pairWithQRURI(uri)
        #expect(paired.publicKeyHex == realKey.hexString)

        try await store.connect(to: paired)
        let deadline = ContinuousClock.now + .seconds(5)
        while !store.connectionState.isConnected, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.connectionState.isConnected)
        #expect(store.activeTransportRoute == .tailscaleDirect(host: "127.0.0.1", port: realHostFixture.port))
        await store.disconnect(reason: "done")
    }

    @Test("Reconnect claims operationState before awaiting DNS so concurrent connect is rejected")
    func reconnectClaimsOperationStateBeforeDNSLookup() async throws {
        let dnsGate = AsyncTestGate()
        let billingClient = CountingStoreKitClient()
        let transport = try RecordingRouteTransport(
            incomingFrames: [makeEdgeWelcomeFrame(hostName: "Slow DNS Mac")]
        )
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: billingClient)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport },
            hostAddressResolver: { host in
                if host == "slow.local" {
                    await dnsGate.enterAndWait()
                    return ["100.80.12.5"]
                }
                return []
            }
        )
        await store.refreshEntitlement()

        let slowHost = PairedHostRecord(
            hostName: "Slow DNS Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://slow.local:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let otherHost = PairedHostRecord(
            hostName: "Other Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1001,
            lastConnectedAtUnixSeconds: nil
        )

        let firstTask = Task { @MainActor in
            try await store.connect(to: slowHost)
        }
        await dnsGate.waitUntilEntered()
        await #expect(throws: ClientPairingError.self) {
            try await store.connect(to: otherHost)
        }
        await dnsGate.release()
        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            try await firstTask.value
        }
        #expect(store.operationState == .idle)
    }

    @Test("Pairing, reconnect, and Connection Check dial verified resolved IP instead of raw hostname")
    func hostnameDialsUseVerifiedResolvedIPWithoutSecondDNSLookup() async throws {
        let billingClient = CountingStoreKitClient()
        let probedHosts = Mutex<[String]>([])
        let transport = try RecordingRouteTransport(
            incomingFrames: [makeEdgeWelcomeFrame(hostName: "LAN Hostname Mac")]
        )
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: billingClient)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: adapter,
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in transport },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                return 3
            },
            hostAddressResolver: { host in
                host == "lan-mac.local" ? ["192.168.1.44"] : []
            }
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let input = ManualPairingInput(
            hostAddress: "lan-mac.local",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "LAN Hostname Mac"
        )
        let paired = try await store.pairWithManualInput(input)
        #expect(await transport.pairAttempts == [.init(host: "192.168.1.44", port: 54321)])

        try await store.connect(to: paired)
        #expect(await transport.connectAttempts == [.init(host: "192.168.1.44", port: 54321)])
        await store.disconnect(reason: "done")

        await store.runConnectionCheck(for: paired, timeoutSeconds: 1.0)
        #expect(probedHosts.withLock { $0 } == ["192.168.1.44"])

        let unresolvable = PairedHostRecord(
            hostName: "Missing DNS Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://missing.local:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        await #expect(throws: (any Error).self) { try await store.connect(to: unresolvable) }
        #expect(await transport.connectAttempts == [.init(host: "192.168.1.44", port: 54321)])
    }
}

private actor AsyncTestGate {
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

private extension ClientTailscaleEdgeTests {
    func verifyResolvedHostnameTailscaleGateAndExpiry() async throws {
        let nowState = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
        let billingClient = CountingStoreKitClient()
        let probedHosts = Mutex<[String]>([])
        let transport = try RecordingRouteTransport(
            incomingFrames: [makeEdgeWelcomeFrame(hostName: "Aliased Host")]
        )
        let store = makeAliasStore(
            billingClient: billingClient,
            now: { nowState.withLock { $0 } },
            transport: transport,
            onProbe: { host in probedHosts.withLock { $0.append(host) } }
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let psk = NoisePreSharedKey.generate()
        let aliasInput = ManualPairingInput(
            hostAddress: "mac.corp.internal",
            portString: "54321",
            hostPublicKeyBase64URL: hostKey.base64URLString,
            preSharedKeyBase64URL: psk.base64URLString,
            hostName: "Aliased Host"
        )
        let legacyAliasRecord = PairedHostRecord(
            hostName: "Aliased Host",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://mac.corp.internal:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await assertFreeBlocksResolvedAlias(
            store: store,
            aliasInput: aliasInput,
            record: legacyAliasRecord,
            transport: transport,
            probedHosts: { probedHosts.withLock { $0 } }
        )

        let expiry = Date(timeIntervalSince1970: 1_700_000_060)
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        await store.refreshEntitlement()
        let pairedAlias = try await store.pairWithManualInput(aliasInput)
        #expect(pairedAlias.endpoints == ["ts://mac.corp.internal:54321"])

        try await store.connect(to: legacyAliasRecord)
        #expect(store.activeTransportRoute == .tailscaleDirect(host: "mac.corp.internal", port: 54321))
        nowState.withLock { $0 = expiry.addingTimeInterval(1) }
        billingClient.setVerifiedEntitlements([])
        await store.refreshEntitlement()
        #expect(store.connectionState == .disconnected)
        #expect(store.upgradePromptReason == .remoteTransport)
    }

    func makeAliasStore(
        billingClient: CountingStoreKitClient,
        now: @escaping @Sendable () -> Date,
        transport: RecordingRouteTransport,
        onProbe: @escaping @Sendable (String) -> Void
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        let adapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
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
            transportFactory: { _ in transport },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                onProbe(host)
                return 5
            },
            hostAddressResolver: { host in
                host == "mac.corp.internal" ? ["100.80.12.5"] : []
            }
        )
    }

    func assertFreeBlocksResolvedAlias(
        store: WorkspaceStore,
        aliasInput: ManualPairingInput,
        record: PairedHostRecord,
        transport: RecordingRouteTransport,
        probedHosts: () -> [String]
    ) async throws {
        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            _ = try await store.pairWithManualInput(aliasInput)
        }
        #expect(await transport.pairAttempts.isEmpty)

        await store.runConnectionCheck(for: record, timeoutSeconds: 1.0)
        #expect(probedHosts().isEmpty)
        if case .tierRestricted = store.diagnosticResults.first?.status {
        } else {
            Issue.record("Expected tierRestricted for hostname resolving to Tailscale IP")
        }

        await #expect(throws: ClientPairingError.remoteTransportRequiresPersonal) {
            try await store.connect(to: record)
        }
        #expect(await transport.connectAttempts.isEmpty)
    }
}

private func makeEdgeWelcomeFrame(hostName: String) throws -> WireFrame {
    let payload = try ControlMessage.welcome(
        protocolVersion: ControlMessage.currentProtocolVersion,
        hostName: hostName,
        displays: [DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)],
        inputEnabled: true
    ).encode()
    return try WireFrame(channel: .control, payload: payload)
}
