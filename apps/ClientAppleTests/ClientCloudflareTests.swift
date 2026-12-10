import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Cloudflare Access Auth, Dual-WSS Pairing, and Tier Gating", .serialized, .timeLimit(.minutes(1)))
struct ClientCloudflareTests {
    @Test(
        "Client pairs, runs Connection Check, and connects over cf:// with Access auth [control:client-cf-auth-and-wss]"
    )
    func clientPairsChecksAndConnectsOverCloudflareNamedTunnel() async throws {
        let jwkFixture = try makeClientES256Fixture(kid: "client-cf-1")
        let validator = try makeClientAccessValidator(fixture: jwkFixture)
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: validator)
        )
        let arbiter = await server.arbiter
        await installWelcomeHandler(on: arbiter, hostName: "Cloud Mac")
        let loopbackPort = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let validJWT = try jwkFixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let nonce = CloudflareAccessWebSignInParser.generateNonce()
        let signInURL = try CloudflareAccessWebSignInParser.buildSignInURL(hostname: "mac.example.com", nonce: nonce)
        #expect(signInURL.path == "/v1/auth/callback")
        let badNonceURL = try #require(
            URL(string: "vetro://cf-access-callback#cf_authorization=\(validJWT)&nonce=wrong-nonce-value")
        )
        #expect(throws: CloudflareWebSignInError.nonceMismatch) {
            _ = try CloudflareAccessWebSignInParser.extractJWT(from: badNonceURL, expectedNonce: nonce)
        }

        let keychain = InMemoryClientKeychainBackend()
        let billingClient = CountingStoreKitClient()
        let store = makeCloudflareStore(
            keychain: keychain,
            billingClient: billingClient,
            webSignInJWT: validJWT,
            loopbackPort: loopbackPort
        )
        await store.refreshEntitlement()

        let freeTicket = await arbiter.beginPairing(mode: .qrCode)
        let cfURI = try PairingPayload(
            hostPublicKey: hostKey.publicKey,
            preSharedKey: freeTicket.preSharedKey,
            expiresAtUnixSeconds: 1_900_000_000,
            endpoints: ["cf://mac.example.com"],
            hostName: "Cloud Mac"
        ).encodeURI()
        await #expect(throws: ClientPairingError.routeNeedsPersonal(.cloudflareTunnel)) {
            _ = try await store.pairWithQRURI(cfURI)
        }
        #expect(store.upgradePromptReason == .cloudflareTunnel)

        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalLifetime.rawValue, expirationDate: nil)
        ])
        await store.refreshEntitlement()

        try await verifyServiceTokenAndWebSignIn(store: store, expectedJWT: validJWT)
        let paired = try await store.pairWithQRURI(cfURI)
        #expect(paired.cloudflareNamedRoute == .cloudflareNamedTunnel(hostname: "mac.example.com"))
        try await verifyCloudflareConnectionCheckAndConnect(store: store, paired: paired, validJWT: validJWT)
    }

    @Test("A Free Cloudflare dial or pairing dial to the included Host starts 0 transports and opens the upgrade sheet")
    func freeCloudflareDialsStartNoTransport() async throws {
        let startedTransports = Mutex(0)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in
                startedTransports.withLock { $0 += 1 }
                return RecordingRouteTransport()
            },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let hostKey = NoisePrivateKey().publicKey
        let tunnelRoute = TransportRoute.cloudflareNamedTunnel(hostname: "mac.example.com")
        let tunnelURI = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: [tunnelRoute.canonicalString],
            hostName: "Cloud Mac"
        ).encodeURI()

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.cloudflareTunnel)) {
            _ = try await store.pairWithQRURI(tunnelURI)
        }
        #expect(store.upgradePromptReason == .cloudflareTunnel)
        store.upgradePromptReason = nil
        let included = PairedHostRecord(
            hostName: "Cloud Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: [tunnelRoute.canonicalString],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(included)
        await store.loadPairedHosts()
        await #expect(throws: ClientPairingError.routeNeedsPersonal(.cloudflareTunnel)) {
            try await store.connect(to: included, preferredRoute: tunnelRoute)
        }
        #expect(store.upgradePromptReason == .cloudflareTunnel)
        store.upgradePromptReason = nil
        await #expect(throws: ClientPairingError.routeNeedsPersonal(.cloudflareTunnel)) {
            try await store.connect(to: included)
        }
        #expect(store.upgradePromptReason == .cloudflareTunnel)
        #expect(startedTransports.withLock { $0 } == 0)
    }

    @Test(
        "Personal lapse disconnects active Cloudflare Dual-WSS session and preserves host [control:client-cf-tier-gate]"
    )
    func personalLapseDisconnectsActiveCloudflareSessionAndPreservesHost() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: peerStore)
        let arbiter = await server.arbiter
        await installWelcomeHandler(on: arbiter, hostName: "Studio Mac")
        let loopbackPort = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let nowBox = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        let billingClient = CountingStoreKitClient()
        let expiry = Date(timeIntervalSince1970: 1_800_000_060)
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalYearly.rawValue, expirationDate: expiry)
        ])
        let store = makeCloudflareStore(
            keychain: InMemoryClientKeychainBackend(),
            billingClient: billingClient,
            webSignInJWT: "header.payload.sig",
            loopbackPort: loopbackPort,
            now: { nowBox.withLock { $0 } }
        )
        await store.refreshEntitlement()

        let ticket = await arbiter.beginPairing(mode: .qrCode)
        let manualInput = ManualPairingInput(
            hostAddress: "cf://studio.example.com",
            portString: "",
            hostPublicKeyBase64URL: hostKey.publicKey.base64URLString,
            preSharedKeyBase64URL: ticket.preSharedKey.base64URLString,
            hostName: "Studio Mac"
        )
        let paired = try await store.pairWithManualInput(manualInput)
        #expect(paired.cloudflareNamedHostname == "studio.example.com")

        try await store.connect(to: paired, preferredRoute: .cloudflareNamedTunnel(hostname: "studio.example.com"))
        try await waitUntilConnected(store)
        #expect(store.activeTransportRoute == .cloudflareNamedTunnel(hostname: "studio.example.com"))

        nowBox.withLock { $0 = Date(timeIntervalSince1970: 1_800_000_120) }
        billingClient.setVerifiedEntitlements([])
        await store.refreshEntitlement()

        #expect(!store.connectionState.isConnected)
        #expect(store.activeTransportRoute == nil)
        #expect(store.upgradePromptReason == .cloudflareTunnel)
        #expect(store.pairedHosts.contains { $0.publicKeyHex == paired.publicKeyHex })
    }

    @Test("Fresh Client pairing on Access-protected cf:// surfaces cloudflareAccessRequired with hostname for retry")
    func freshClientPairingSurfacesCloudflareAccessRequiredAndRetries() async throws {
        let jwkFixture = try makeClientES256Fixture(kid: "fresh-cf-1")
        let validator = try makeClientAccessValidator(fixture: jwkFixture)
        let hostKey = NoisePrivateKey()
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            routeMode: .namedTunnel(accessValidator: validator)
        )
        let arbiter = await server.arbiter
        let loopbackPort = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let validJWT = try jwkFixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let billingClient = CountingStoreKitClient()
        billingClient.setVerifiedEntitlements([
            VerifiedEntitlement(productID: StoreKitProductID.personalLifetime.rawValue, expirationDate: nil)
        ])
        let store = makeCloudflareStore(
            keychain: InMemoryClientKeychainBackend(),
            billingClient: billingClient,
            webSignInJWT: validJWT,
            loopbackPort: loopbackPort
        )
        await store.refreshEntitlement()

        let ticket = await arbiter.beginPairing(mode: .qrCode)
        let uri = try PairingPayload(
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            expiresAtUnixSeconds: 1_900_000_000,
            endpoints: ["cf://fresh-mac.example.com"],
            hostName: "Fresh Mac"
        ).encodeURI()

        do {
            _ = try await store.pairWithQRURI(uri)
            Issue.record("Expected cloudflareAccessRequired on first pairing without Access credentials")
        } catch {
            if case let .cloudflareAccessRequired(hostname, _) = error {
                #expect(hostname == "fresh-mac.example.com")
            } else {
                Issue.record("Expected cloudflareAccessRequired, got \(error)")
            }
        }

        _ = try await store.signInToCloudflareAccessWeb(hostname: "fresh-mac.example.com")
        let paired = try await store.pairWithQRURI(uri)
        #expect(paired.cloudflareNamedHostname == "fresh-mac.example.com")
    }

    @Test(
        "Dismissing QR Cloudflare auth prompt never retries old QR URI when saving manual credentials for another host"
    )
    func pairingCloudflareAuthPromptBindsRetryToTriggeringHostAndInput() throws {
        var authState = PairingCloudflareAuthState()
        let qrURI = "vetro://pair?h=host-a&e=2000"
        authState.recordAuthRequired(hostname: "host-a.example.com", retrySource: .qrURI(qrURI))
        #expect(authState.presentedPrompt?.hostname == "host-a.example.com")

        authState.dismissPresented()
        #expect(authState.presentedPrompt == nil)

        var manualInput = ManualPairingInput()
        manualInput.hostAddress = "cf://host-b.example.com"
        authState.openManualConfiguration(forHostname: "host-b.example.com", currentManualInput: manualInput)
        let manualPrompt = try #require(authState.presentedPrompt)
        #expect(manualPrompt.hostname == "host-b.example.com")
        #expect(authState.consumeRetryOnSave(for: manualPrompt) == nil)

        authState.openPendingRetryPrompt()
        let retryPrompt = try #require(authState.presentedPrompt)
        #expect(retryPrompt.hostname == "host-a.example.com")
        #expect(authState.consumeRetryOnSave(for: retryPrompt) == .qrURI(qrURI))
    }

    @Test("Late save from dismissed Cloudflare auth prompt never dismisses a newer prompt or retries stale pairing")
    func staleDismissedPromptSaveNeverDismissesNewerPromptOrRetries() throws {
        var authState = PairingCloudflareAuthState()
        let qrURI = "vetro://pair?h=host-a&e=2000"
        authState.recordAuthRequired(hostname: "host-a.example.com", retrySource: .qrURI(qrURI))
        let dismissedPrompt = try #require(authState.presentedPrompt)

        authState.dismissPresented()
        authState.openPendingRetryPrompt()
        let reopenedPrompt = try #require(authState.presentedPrompt)
        #expect(reopenedPrompt.id != dismissedPrompt.id)
        #expect(authState.consumeRetryOnSave(for: dismissedPrompt) == nil)
        #expect(authState.presentedPrompt == reopenedPrompt)

        authState.dismissPresented()
        var manualInput = ManualPairingInput()
        manualInput.hostAddress = "cf://host-b.example.com"
        authState.openManualConfiguration(forHostname: "host-b.example.com", currentManualInput: manualInput)
        let newerPrompt = try #require(authState.presentedPrompt)
        #expect(authState.consumeRetryOnSave(for: reopenedPrompt) == nil)
        #expect(authState.presentedPrompt == newerPrompt)
    }
}

@MainActor
private func verifyServiceTokenAndWebSignIn(store: WorkspaceStore, expectedJWT: String) async throws {
    try await store.saveCloudflareServiceToken(
        clientID: "cid-1",
        clientSecret: "csec-1",
        forHostname: "mac.example.com"
    )
    #expect(
        await store.cloudflareAuth(forHostname: "mac.example.com")
            == .serviceToken(clientID: "cid-1", clientSecret: "csec-1")
    )
    try await store.clearCloudflareAuth(forHostname: "mac.example.com")
    #expect(await store.cloudflareAuth(forHostname: "mac.example.com") == .none)
    let signedInJWT = try await store.signInToCloudflareAccessWeb(hostname: "mac.example.com")
    #expect(signedInJWT == expectedJWT)
    #expect(await store.cloudflareAuth(forHostname: "mac.example.com") == .accessJWT(expectedJWT))
}

@MainActor
private func verifyCloudflareConnectionCheckAndConnect(
    store: WorkspaceStore,
    paired: PairedHostRecord,
    validJWT: String
) async throws {
    try await store.clearCloudflareAuth(forHostname: "mac.example.com")
    await store.runConnectionCheck(for: paired, timeoutSeconds: 2.0)
    #expect(store.diagnosticResults.count == 1)
    if case .authFailed = store.diagnosticResults[0].status {} else {
        Issue.record("Expected authFailed without CF Access JWT, got \(store.diagnosticResults[0].status)")
    }

    try await store.saveCloudflareAccessJWT(validJWT, forHostname: "mac.example.com")
    await store.runConnectionCheck(for: paired, timeoutSeconds: 2.0)
    if case .reachable = store.diagnosticResults[0].status {} else {
        Issue.record("Expected reachable with valid CF Access JWT, got \(store.diagnosticResults[0].status)")
    }

    try await store.connect(to: paired, preferredRoute: .cloudflareNamedTunnel(hostname: "mac.example.com"))
    #expect(store.activeTransportRoute == .cloudflareNamedTunnel(hostname: "mac.example.com"))
    try await waitUntilConnected(store)
    await store.disconnect(reason: "test complete")
}

@MainActor
private func makeCloudflareStore(
    keychain: InMemoryClientKeychainBackend,
    billingClient: CountingStoreKitClient,
    webSignInJWT: String,
    loopbackPort: UInt16,
    now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) }
) -> WorkspaceStore {
    let adapter = StoreKitEntitlementAdapter(
        entitlementMode: .storeKitManaged,
        billingClient: billingClient,
        currentDate: now
    )
    return WorkspaceStore(
        hostStore: PairedHostStore(backend: keychain),
        identityStore: ClientIdentityStore(backend: keychain),
        groupStore: DeviceGroupStore(backend: keychain),
        cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
        cloudflareWebSignIn: LoopbackOriginWebSignInProvider(loopbackPort: loopbackPort, jwt: webSignInJWT),
        entitlementAdapter: adapter,
        enableBonjour: false,
        clock: { Int64(now().timeIntervalSince1970) },
        dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
            let isQuick = if case .cloudflareQuickTunnel = route {
                true
            } else {
                false
            }
            return try DualWebSocketEndpoint(loopbackPort: loopbackPort, auth: auth, isQuickTunnel: isQuick)
        }
    )
}

@MainActor
private func waitUntilConnected(_ store: WorkspaceStore) async throws {
    for _ in 0 ..< 100 {
        if store.connectionState.isConnected {
            return
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Timed out waiting for Client WorkspaceStore connected state")
}

private func installWelcomeHandler(on arbiter: HostSessionArbiter, hostName: String) async {
    await arbiter.setFrameHandler { sessionID, action, arbiter in
        if case .acceptControl(.hello) = action {
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            if let payload = try? ControlMessage.welcome(
                   WelcomePayload(hostName: hostName, displays: [display], inputEnabled: true)
               ).encode(),
               let frame = try? WireFrame(channel: .control, payload: payload) {
                try? await arbiter.sendFrame(frame, forSession: sessionID)
            }
        }
    }
}

private final class ClientNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct LoopbackOriginWebSignInProvider: CloudflareAccessWebSignInProviding {
    let loopbackPort: UInt16
    let jwt: String

    func signIn(hostname: String, callbackScheme: String) async throws(CloudflareWebSignInError) -> String {
        let nonce = CloudflareAccessWebSignInParser.generateNonce()
        let publicURL = try CloudflareAccessWebSignInParser.buildSignInURL(
            hostname: hostname,
            callbackScheme: callbackScheme,
            nonce: nonce
        )
        guard var components = URLComponents(url: publicURL, resolvingAgainstBaseURL: false) else {
            throw .invalidHostname
        }
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(loopbackPort)
        guard let originURL = components.url else {
            throw .invalidHostname
        }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: ClientNoRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: originURL, timeoutInterval: 5.0)
        request.setValue(jwt, forHTTPHeaderField: "Cf-Access-Jwt-Assertion")
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch {
            throw .sessionFailed("\(error)")
        }
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 302,
              let location = http.value(forHTTPHeaderField: "Location"),
              let callbackURL = URL(string: location)
        else {
            throw .missingToken
        }
        return try CloudflareAccessWebSignInParser.extractJWT(from: callbackURL, expectedNonce: nonce)
    }
}

private struct StaticClientJWKSFetcher: CloudflareJWKSFetcher {
    let data: Data
    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        data
    }
}

private struct ClientJWKFixture {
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

private func makeClientAccessValidator(fixture: ClientJWKFixture) throws -> CloudflareAccessJWKSValidator {
    let jwksJSON = try JSONSerialization.data(withJSONObject: ["keys": [fixture.jwk]])
    let policy = CloudflareAccessPolicy(
        teamDomain: "comonad.cloudflareaccess.com",
        requiredAudience: "vetro-aud",
        allowedEmails: ["owner@comonad.co.uk"]
    )
    return try CloudflareAccessJWKSValidator(
        policy: policy,
        fetcher: StaticClientJWKSFetcher(data: jwksJSON),
        clock: { 1_800_000_000 }
    )
}

private func makeClientES256Fixture(kid: String) throws -> ClientJWKFixture {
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
    return ClientJWKFixture(jwk: jwk) { claims in
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: claims)
        let signingInput = "\(NoiseEncoding.encodeBase64URL(headerData)).\(NoiseEncoding.encodeBase64URL(payloadData))"
        let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
    }
}
