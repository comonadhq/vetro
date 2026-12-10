import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Settings Cloudflare Row and Page", .serialized, .timeLimit(.minutes(1)))
struct ClientCloudflareSettingsTests {
    @Test(
        "Settings Cloudflare summary maps Free, empty, and paired tunnel credential states [control:client-cf-settings]"
    )
    func settingsSummaryMapsFreeEmptyAndPairedCredentialStates() {
        let studio = makeHost(
            "Studio Mac",
            hex: "a",
            endpoints: ["lan://192.168.1.10:47800", "cf://studio.example.com"]
        )
        let mini = makeHost(
            "Mac mini",
            hex: "b",
            endpoints: ["cf://mini.example.com", "cfq://amber-fox.trycloudflare.com"]
        )
        let air = makeHost("MacBook Air", hex: "c", endpoints: ["cf://air.example.com"])
        let lanOnly = makeHost("Office Mac", hex: "d", endpoints: ["lan://192.168.1.20:47800"])

        let freeSummary = CloudflareSettingsSummary.build(
            hosts: [studio],
            isCloudflareUnlocked: false,
            credentialsByHostname: [:]
        )
        #expect(freeSummary.statusWord == "Personal")
        #expect(freeSummary.requiresPersonal)
        #expect(CloudflareSettingsSummary.rowStatusWord(hosts: [studio], isCloudflareUnlocked: false) == "Personal")

        let emptySummary = CloudflareSettingsSummary.build(
            hosts: [lanOnly],
            isCloudflareUnlocked: true,
            credentialsByHostname: [:]
        )
        #expect(emptySummary.statusWord == "Off")
        #expect(!emptySummary.requiresPersonal)
        #expect(emptySummary.rows.isEmpty)

        let populated = CloudflareSettingsSummary.build(
            hosts: [studio, mini, air, lanOnly],
            isCloudflareUnlocked: true,
            credentialsByHostname: [
                "studio.example.com": .serviceToken(clientID: "cid", clientSecret: "csec"),
                "mini.example.com": .accessJWT("header.payload.sig")
            ]
        )
        #expect(populated.statusWord == "3 Macs")
        #expect(CloudflareSettingsSummary.rowStatusWord(hosts: [studio], isCloudflareUnlocked: true) == "1 Mac")
        #expect(populated.rows.map(\.credentialState) == [.serviceToken, .browserSignIn, .quickTunnel, .none])
        #expect(populated.rows.map(\.credentialState.label) == [
            "Service Token", "Browser Sign-In", "Quick Tunnel", "No Access Credentials"
        ])
        assertNoForbiddenCopy(in: [freeSummary, emptySummary, populated])
    }

    @Test("Connection Check surfaces Cloudflare Access auth failure before credentials and passes after JWT is saved")
    func connectionCheckSurfacesAccessAuthErrorAndRecoversWithJWT() async throws {
        let jwk = try makeSettingsTestES256Fixture(kid: "cf-settings-1")
        let keychain = InMemoryClientKeychainBackend()
        let identityStore = ClientIdentityStore(backend: keychain)
        let clientIdentity = try identityStore.loadOrCreateStaticKey()
        let loopback = try await startAccessProtectedLoopbackServer(
            jwk: jwk,
            clientPublicKey: clientIdentity.key.publicKey
        )
        do {
            let store = makeSelfBuiltCloudflareStore(keychain: keychain, loopbackPort: loopback.port)
            await store.refreshEntitlement()
            let host = PairedHostRecord(
                hostName: "Cloud Mac",
                publicKeyHex: loopback.hostKey.publicKey.hexString,
                endpoints: ["cf://cloud-mac.example.com"],
                pairedAtUnixSeconds: 1_800_000_000,
                lastConnectedAtUnixSeconds: nil
            )

            await store.runConnectionCheck(for: host)
            let failedResult = try #require(store.diagnosticResults.first)
            if case let .authFailed(reason) = failedResult.status {
                #expect(!reason.isEmpty)
            } else {
                Issue.record(
                    Comment(
                        rawValue: "expected authFailed when Access credentials are missing, got \(failedResult.status)"
                    )
                )
            }

            let jwt = try jwk.signOwnerJWT(email: "owner@comonad.co.uk")
            try await store.saveCloudflareAccessJWT(jwt, forHostname: "cloud-mac.example.com")
            await store.runConnectionCheck(for: host)
            let passedResult = try #require(store.diagnosticResults.first)
            if case .reachable = passedResult.status {} else {
                Issue.record(
                    Comment(rawValue: "expected reachable after saving Access JWT, got \(passedResult.status)")
                )
            }
        } catch {
            await loopback.server.stop()
            throw error
        }
        await loopback.server.stop()
    }

    @Test("Cellular initial connect skips unreachable LAN route and dials Cloudflare Tunnel immediately")
    func cellularInitialDialSkipsLANRouteAndConnectsOverCloudflare() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = try CellularDialRecordingTransport(hostName: "Cloud Mac")
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)

        let host = makeHost(
            "Cloud Mac",
            hex: "e",
            endpoints: ["lan://192.168.1.148:56534", "cf://cloud-mac.example.com"]
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        try await store.connect(to: host)
        #expect(await transport.lanDialCount == 0)
        #expect(await transport.dualWSSDialCount == 1)
        #expect(store.activeTransportRoute == .cloudflareNamedTunnel(hostname: "cloud-mac.example.com"))
        await store.disconnect(reason: "test complete")

        let lanOnlyHost = makeHost("LAN Mac", hex: "f", endpoints: ["lan://192.168.1.148:56534"])
        try await hostStore.saveHost(lanOnlyHost)
        await store.loadPairedHosts()
        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            try await store.connect(to: lanOnlyHost)
        }
        #expect(await transport.lanDialCount == 1)
        #expect(await transport.lastLANTimeout == 5.0)
    }

    @Test("Connection Check host-scoped cancel and result filtering isolate concurrent Macs")
    func connectionCheckIsolatesResultsAndCancelByHost() async {
        let probeGate = LifecycleGate()
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                await probeGate.enterAndWait()
                return 42
            },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let hostA = makeHost("Mac A", hex: "1", endpoints: ["cf://mac-a.example.com"])
        let hostB = makeHost("Mac B", hex: "2", endpoints: ["cf://mac-b.example.com"])

        let checkB = Task { @MainActor in
            await store.runConnectionCheck(for: hostB)
        }
        await probeGate.waitUntilEntered()
        store.cancelConnectionCheck(forHostPublicKeyHex: hostA.publicKeyHex)
        await probeGate.release()
        await checkB.value

        #expect(store.diagnosticHost?.publicKeyHex == hostB.publicKeyHex)
        #expect(store.diagnosticResults.count == 1)
        #expect(ConnectionCheckSheetView.displayedDiagnosticResults(
            for: hostA,
            diagnosticHost: store.diagnosticHost,
            results: store.diagnosticResults
        ).isEmpty)
        #expect(ConnectionCheckSheetView.displayedDiagnosticResults(
            for: hostB,
            diagnosticHost: store.diagnosticHost,
            results: store.diagnosticResults
        ).count == 1)
    }

    @Test("Explicit Cloudflare route selection replaces a stuck connecting dial")
    func explicitCloudflareRouteReplacesStuckConnectingAttempt() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let stuckTransport = try CellularDialRecordingTransport(hostName: "Cloud Mac", pauseOnLAN: true)
        let replacementTransport = try CellularDialRecordingTransport(hostName: "Cloud Mac")
        let nextIndex = Mutex(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current -> Int in
                    current += 1
                    return current
                }
                return index == 1 ? stuckTransport : replacementTransport
            },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let host = makeHost(
            "Cloud Mac",
            hex: "e",
            endpoints: ["lan://192.168.1.148:56534", "cf://cloud-mac.example.com"]
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        let stuckTask = Task { @MainActor in
            try? await store.connect(to: host)
        }
        await stuckTransport.waitUntilLANDialPaused()
        #expect(store.operationState == .connecting)

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "cloud-mac.example.com")
        try await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        await stuckTask.value

        #expect(await stuckTransport.wasClosed)
        #expect(await replacementTransport.dualWSSDialCount == 1)
        #expect(store.activeTransportRoute == cfRoute)
        for _ in 0 ..< 100 where !store.connectionState.isConnected {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.connectionState.isConnected)
        #expect(store.operationState == .idle)
        await store.disconnect(reason: "test complete")
    }

    private func makeHost(_ name: String, hex: String, endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: String(repeating: hex, count: 64),
            endpoints: endpoints,
            pairedAtUnixSeconds: 1_800_000_000,
            lastConnectedAtUnixSeconds: nil
        )
    }

    private func assertNoForbiddenCopy(in summaries: [CloudflareSettingsSummary]) {
        let allCopy = summaries.flatMap { [$0.title, $0.subtitle] } + [CloudflareSettingsSummary.footerDisclaimer]
        for line in allCopy {
            let lowered = line.lowercased()
            #expect(!lowered.contains("http://"))
            #expect(!lowered.contains("https://"))
            #expect(!lowered.contains("github"))
            #expect(!lowered.contains("vetro_disable_billing"))
        }
    }

    private struct LoopbackAccessServer {
        let server: HostDualWebSocketServer
        let port: UInt16
        let hostKey: NoisePrivateKey
    }

    private func startAccessProtectedLoopbackServer(
        jwk: SettingsES256Fixture,
        clientPublicKey: NoisePublicKey
    ) async throws -> LoopbackAccessServer {
        let jwksData = try JSONSerialization.data(withJSONObject: ["keys": [jwk.jwk]])
        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "vetro-aud",
            allowedEmails: ["owner@comonad.co.uk"]
        )
        let validator = try CloudflareAccessJWKSValidator(
            policy: policy,
            fetcher: SettingsStaticJWKSFetcher(data: jwksData),
            clock: { 1_800_000_000 }
        )
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientPublicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let hostKey = NoisePrivateKey()
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: validator),
            clock: { 1_800_000_000 }
        )
        let port = try await server.listen(port: 0)
        return LoopbackAccessServer(server: server, port: port, hostKey: hostKey)
    }

    private func makeSelfBuiltCloudflareStore(
        keychain: InMemoryClientKeychainBackend,
        loopbackPort: UInt16
    ) -> WorkspaceStore {
        WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                let isQuick = if case .cloudflareQuickTunnel = route {
                    true
                } else {
                    false
                }
                return try DualWebSocketEndpoint(loopbackPort: loopbackPort, auth: auth, isQuickTunnel: isQuick)
            },
            networkPathMonitor: nil
        )
    }
}

private struct SettingsStaticJWKSFetcher: CloudflareJWKSFetcher {
    let data: Data
    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        data
    }
}

private struct SettingsES256Fixture {
    let jwk: [String: String]
    let signJWT: ([String: Any]) throws -> String

    func signOwnerJWT(email: String) throws -> String {
        try signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["vetro-aud"],
            "exp": 1_800_000_900,
            "email": email
        ])
    }
}

private func makeSettingsTestES256Fixture(kid: String) throws -> SettingsES256Fixture {
    let privateKey = P256.Signing.PrivateKey()
    let rawPub = privateKey.publicKey.rawRepresentation
    let jwk: [String: String] = [
        "kid": kid,
        "kty": "EC",
        "crv": "P-256",
        "alg": "ES256",
        "x": NoiseEncoding.encodeBase64URL(Data(rawPub.prefix(32))),
        "y": NoiseEncoding.encodeBase64URL(Data(rawPub.suffix(32)))
    ]
    return SettingsES256Fixture(jwk: jwk) { claims in
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: claims)
        let headerEncoded = NoiseEncoding.encodeBase64URL(headerData)
        let payloadEncoded = NoiseEncoding.encodeBase64URL(payloadData)
        let signingInput = "\(headerEncoded).\(payloadEncoded)"
        let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
    }
}

private actor CellularDialRecordingTransport: ClientTransportSession {
    private let welcomeFrame: WireFrame
    private let pauseOnLAN: Bool
    private var deliveredWelcome = false
    private var closed = false
    private var lanPauseContinuation: CheckedContinuation<Void, Never>?
    private var receiveContinuation: CheckedContinuation<Void, Never>?
    private var lanEnteredWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var lanDialCount = 0
    private(set) var dualWSSDialCount = 0
    private(set) var lastLANTimeout: TimeInterval?

    var wasClosed: Bool {
        closed
    }

    init(hostName: String, pauseOnLAN: Bool = false) throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let payload = try ControlMessage.welcome(
            protocolVersion: ControlMessage.currentProtocolVersion,
            hostName: hostName,
            displays: [display],
            inputEnabled: true
        ).encode()
        welcomeFrame = try WireFrame(channel: .control, payload: payload)
        self.pauseOnLAN = pauseOnLAN
    }

    func waitUntilLANDialPaused() async {
        if lanDialCount > 0 {
            return
        }
        await withCheckedContinuation { continuation in
            lanEnteredWaiters.append(continuation)
        }
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        lanDialCount += 1
        throw .requestTimedOut
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: "", port: 0, hostPublicKey: NoisePrivateKey().publicKey, timeoutSeconds: 5.0)
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        lanDialCount += 1
        lastLANTimeout = timeoutSeconds
        for waiter in lanEnteredWaiters {
            waiter.resume()
        }
        lanEnteredWaiters.removeAll()
        if pauseOnLAN, !closed {
            await withCheckedContinuation { continuation in
                if closed {
                    continuation.resume()
                } else {
                    lanPauseContinuation = continuation
                }
            }
        }
        throw .requestTimedOut
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        dualWSSDialCount += 1
        return "654321"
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
        lanPauseContinuation?.resume()
        lanPauseContinuation = nil
        wakeReceiver()
    }
}
