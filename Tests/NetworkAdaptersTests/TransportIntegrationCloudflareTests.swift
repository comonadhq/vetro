import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Cloudflare Dual-WSS and JWKS", .serialized, .timeLimit(.minutes(1)))
struct TransportIntegrationCloudflareTests {
    @Test("Named Tunnel Dual-WSS pairs, reconnects, and streams media [control:cf-wss-named-tunnel]")
    func namedTunnelDualWSSRoundTrip() async throws {
        let hostKey = NoisePrivateKey()
        let server = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
        let receivedControls = Mutex<[ControlMessage]>([])
        let arbiter = await server.arbiter
        await installPingEcho(on: arbiter) { message in
            receivedControls.withLock { $0.append(message) }
        }
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let clientKey = NoisePrivateKey()
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port)

        let ticket = await arbiter.beginPairing(mode: .qrCode)
        let pairResult = try await client.pair(
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            ticketID: ticket.ticketID,
            preSharedKey: ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        #expect(pairResult.hostPublicKey == hostKey.publicKey)
        #expect(await arbiter.activeTransportKind == .cloudflareNamedTunnel)

        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 101).encode())
        try await client.sendFrame(pingFrame)
        let pongFrame = try await client.receiveFrame()
        #expect(try ControlMessage.decode(pongFrame.payload) == .pong(timestampMs: 101))

        let videoPacket = try makeTestVideoPacket(sequence: 7, payloadByte: 0x2A, size: 4096)
        try await arbiter.sendFrame(WireFrame(channel: .video, payload: videoPacket.encode()))
        let receivedVideo = try await client.receiveFrame()
        #expect(receivedVideo.channel == .video)
        #expect(try VideoFramePacket.decode(receivedVideo.payload) == videoPacket)

        await client.close()
        let reconnectClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await reconnectClient.close() } }
        let reconnectResult = try await reconnectClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        #expect(reconnectResult.hostPublicKey == hostKey.publicKey)
        #expect(receivedControls.withLock { $0 } == [.ping(timestampMs: 101)])
    }

    @Test("Cloudflare Access JWKS rejects missing/invalid JWT before Noise [control:cf-jwks-gate]")
    func cloudflareAccessJWKSRejectsBeforeNoise() async throws {
        let fixture = try makeIntegrationES256Fixture(kid: "cf-edge-1")
        let validator = try makeIntegrationAccessValidator(fixture: fixture)
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = try await makeSinglePeerStore(id: "c1", name: "iPhone", publicKey: clientKey.publicKey)
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: validator)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let unauthClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await unauthClient.close() } }
        try await expectDualWSSUnauthorized(
            client: unauthClient,
            endpoint: DualWebSocketEndpoint(loopbackPort: port, auth: .none),
            hostPublicKey: hostKey.publicKey
        )
        #expect(await server.noiseHandshakeAttemptCount == 0)

        let wrongEmailJWT = try fixture.signOwnerJWT(email: "attacker@example.com")
        try await expectDualWSSForbidden(
            client: unauthClient,
            endpoint: DualWebSocketEndpoint(loopbackPort: port, auth: .accessJWT(wrongEmailJWT)),
            hostPublicKey: hostKey.publicKey
        )
        #expect(await server.noiseHandshakeAttemptCount == 0)

        let validJWT = try fixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let validClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await validClient.close() } }
        let validEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .accessJWT(validJWT))
        let result = try await validClient.connect(endpoint: validEndpoint, hostPublicKey: hostKey.publicKey)
        #expect(result.hostPublicKey == hostKey.publicKey)
        #expect(await server.noiseHandshakeAttemptCount == 1)
    }

    @Test("Stalled media drops pre-encryption with 0 control HOL blocks [control:cf-dual-wss-hol]")
    func stalledMediaNeverBlocksControlOrDesyncsNonces() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = try await makeSinglePeerStore(id: "c1", name: "iPhone", publicKey: clientKey.publicKey)
        let server = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: peerStore)
        let mediaGate = MediaWriteGate()
        await server.setMediaWriteInterceptor { payload, stream throws(NetworkAdapterError) in
            await mediaGate.pauseFirstWriteIfArmed()
            try await stream.sendBinaryMessage(payload)
        }
        let arbiter = await server.arbiter
        await installPingEcho(on: arbiter)
        let port = try await server.listen(port: 0)
        defer {
            Task {
                await mediaGate.release()
                await server.stop()
            }
        }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        let sessionID = try #require(await arbiter.waitForActiveSessionID())

        for seq in UInt64(1) ... 12 {
            let packet = try makeTestVideoPacket(sequence: seq, payloadByte: UInt8(seq), size: 2048)
            try await arbiter.sendFrame(WireFrame(channel: .video, payload: packet.encode()), forSession: sessionID)
            if seq == 1 {
                #expect(await mediaGate.waitUntilFirstWritePaused())
            }
        }
        #expect(await server.droppedMediaFrameCount() >= 9)

        for ts in UInt64(1) ... 6 {
            let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: ts).encode())
            try await client.sendFrame(ping)
            let reply = try await client.receiveFrame()
            #expect(reply.channel == .control)
            #expect(try ControlMessage.decode(reply.payload) == .pong(timestampMs: ts))
        }

        await mediaGate.release()
        let firstDecoded = try await VideoFramePacket.decode(client.receiveFrame().payload)
        let latestDecoded = try await VideoFramePacket.decode(client.receiveFrame().payload)
        #expect(firstDecoded.sequence == 1)
        #expect(latestDecoded.sequence == 12)
    }

    @Test("Quick Tunnel requires Host approval, allows reconnect, expires idle [control:cf-quick-tunnel]")
    func quickTunnelApprovalPinnedReconnectAndIdleExpiry() async throws {
        let hostKey = NoisePrivateKey()
        let nowBox = Mutex<Int64>(1_800_000_000)
        let peerStore = InMemoryPeerStore()
        let approvalCounter = Mutex<Int>(0)
        let approvalAllowed = Mutex<Bool>(false)
        let quickGuard = QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 120)

        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .quickTunnel(guard: quickGuard, startedAtUnixSeconds: 1_800_000_000),
            clock: { nowBox.withLock { $0 } },
            quickTunnelApprovalVerifier: { _ in
                approvalCounter.withLock { $0 += 1 }
                return approvalAllowed.withLock { $0 }
            }
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port, isQuickTunnel: true)
        let clientKey = NoisePrivateKey()
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }

        let arbiter = await server.arbiter
        let deniedTicket = await arbiter.beginPairing(mode: .qrCode)
        await expectDualWSSError(.quickTunnelApprovalDenied) {
            _ = try await client.pair(
                endpoint: endpoint,
                hostPublicKey: hostKey.publicKey,
                ticketID: deniedTicket.ticketID,
                preSharedKey: deniedTicket.preSharedKey
            )
        }
        #expect(try await peerStore.loadPeers().isEmpty)

        approvalAllowed.withLock { $0 = true }
        let approvedTicket = await arbiter.beginPairing(mode: .qrCode)
        _ = try await client.pair(
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            ticketID: approvedTicket.ticketID,
            preSharedKey: approvedTicket.preSharedKey
        )
        #expect(approvalCounter.withLock { $0 } == 2)
        await client.close()

        let reconnectClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await reconnectClient.close() } }
        _ = try await reconnectClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        #expect(approvalCounter.withLock { $0 } == 2)
        await reconnectClient.close()

        nowBox.withLock { $0 += 180 }
        await expectDualWSSError(.quickTunnelExpired) {
            _ = try await reconnectClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey)
        }
    }

    @Test("Origin /v1/auth/callback validates Access JWT and redirects fragment token to vetro://")
    func originAuthCallbackTransfersAccessJWTToCustomSchemeWithNonce() async throws {
        let fixture = try makeIntegrationES256Fixture(kid: "cf-handoff-1")
        let validator = try makeIntegrationAccessValidator(fixture: fixture)
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = try await makeSinglePeerStore(id: "c1", name: "iPhone", publicKey: clientKey.publicKey)
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: validator)
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let nonce = "nonce-0123456789abcdef"
        let callbackURL = try #require(
            URL(string: "http://127.0.0.1:\(port)/v1/auth/callback?redirect=vetro://cf-access-callback&nonce=\(nonce)")
        )
        let unauthResponse = try await fetchWithoutRedirect(url: callbackURL, headers: [:])
        #expect(unauthResponse.statusCode == 401)

        let validJWT = try fixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let badRedirectURL = try #require(
            URL(string: "http://127.0.0.1:\(port)/v1/auth/callback?redirect=https://evil.example&nonce=\(nonce)")
        )
        let badRedirect = try await fetchWithoutRedirect(
            url: badRedirectURL,
            headers: ["Cf-Access-Jwt-Assertion": validJWT]
        )
        #expect(badRedirect.statusCode == 400)

        let redirect = try await fetchWithoutRedirect(
            url: callbackURL,
            headers: ["Cf-Access-Jwt-Assertion": validJWT]
        )
        #expect(redirect.statusCode == 302)
        #expect(redirect.value(forHTTPHeaderField: "Cache-Control")?.contains("no-store") == true)
        let location = try #require(redirect.value(forHTTPHeaderField: "Location"))
        #expect(location.hasPrefix("vetro://cf-access-callback#"))
        #expect(location.contains("cf_authorization=\(validJWT)"))
        #expect(location.contains("nonce=\(nonce)"))
    }
}

private extension TransportIntegrationCloudflareTests {
    func expectDualWSSUnauthorized(
        client: ClientDualWebSocketTransport,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async {
        do {
            _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostPublicKey)
            Issue.record("Expected Cloudflare Access 401 unauthorized")
        } catch {
            if case .cloudflareAccessUnauthorized = error {} else {
                Issue.record("Expected cloudflareAccessUnauthorized, got \(error)")
            }
        }
    }

    func expectDualWSSForbidden(
        client: ClientDualWebSocketTransport,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async {
        do {
            _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostPublicKey)
            Issue.record("Expected Cloudflare Access 403 forbidden")
        } catch {
            if case .cloudflareAccessForbidden = error {} else {
                Issue.record("Expected cloudflareAccessForbidden, got \(error)")
            }
        }
    }

    func expectDualWSSError(
        _ expected: NetworkAdapterError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected error \(expected)")
        } catch {
            #expect(error as? NetworkAdapterError == expected)
        }
    }
}

private actor MediaWriteGate {
    private var hasPaused = false
    private var released = false
    private var pausedWaiter: CheckedContinuation<Bool, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pauseFirstWriteIfArmed() async {
        guard !hasPaused, !released else {
            return
        }
        hasPaused = true
        pausedWaiter?.resume(returning: true)
        pausedWaiter = nil
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiter = continuation
            }
        }
    }

    func waitUntilFirstWritePaused() async -> Bool {
        if hasPaused {
            return true
        }
        return await withCheckedContinuation { continuation in
            pausedWaiter = continuation
        }
    }

    func release() {
        released = true
        pausedWaiter?.resume(returning: false)
        pausedWaiter = nil
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

func makeTestVideoPacket(sequence: UInt64, payloadByte: UInt8, size: Int) throws -> VideoFramePacket {
    try VideoFramePacket(
        sequence: sequence,
        timestampUs: sequence * 16000,
        codec: .hevc,
        isKeyframe: sequence == 1 || sequence == 7 || sequence == 12,
        width: 1280,
        height: 720,
        payload: Data(repeating: payloadByte, count: size)
    )
}

func installPingEcho(
    on arbiter: HostSessionArbiter,
    onControl: (@Sendable (ControlMessage) -> Void)? = nil
) async {
    await arbiter.setFrameHandler { sessionID, action, arbiter in
        if case let .acceptControl(message) = action {
            onControl?(message)
            if case let .ping(ts) = message,
               let pong = try? ControlMessage.pong(timestampMs: ts).encode(),
               let frame = try? WireFrame(channel: .control, payload: pong) {
                try? await arbiter.sendFrame(frame, forSession: sessionID)
            }
        }
    }
}

func makeSinglePeerStore(
    id: String,
    name: String,
    publicKey: NoisePublicKey
) async throws -> InMemoryPeerStore {
    let store = InMemoryPeerStore()
    try await store.savePeer(PairedPeer(id: id, name: name, publicKey: publicKey, pairedAtUnixSeconds: 100))
    return store
}

struct StaticJWKSFetcher: CloudflareJWKSFetcher {
    let data: Data
    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        data
    }
}

struct IntegrationJWKFixture {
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

func makeIntegrationAccessValidator(fixture: IntegrationJWKFixture) throws -> CloudflareAccessJWKSValidator {
    let jwksJSON = try JSONSerialization.data(withJSONObject: ["keys": [fixture.jwk]])
    let policy = CloudflareAccessPolicy(
        teamDomain: "comonad.cloudflareaccess.com",
        requiredAudience: "vetro-aud",
        allowedEmails: ["owner@comonad.co.uk"]
    )
    return try CloudflareAccessJWKSValidator(
        policy: policy,
        fetcher: StaticJWKSFetcher(data: jwksJSON),
        clock: { 1_800_000_000 }
    )
}

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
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

private func fetchWithoutRedirect(url: URL, headers: [String: String]) async throws -> HTTPURLResponse {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    let session = URLSession(configuration: config, delegate: NoRedirectSessionDelegate(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url, timeoutInterval: 5.0)
    for (header, value) in headers {
        request.setValue(value, forHTTPHeaderField: header)
    }
    let (_, response) = try await session.data(for: request)
    return try #require(response as? HTTPURLResponse)
}

func makeIntegrationES256Fixture(kid: String) throws -> IntegrationJWKFixture {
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
    return IntegrationJWKFixture(jwk: jwk) { claims in
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: claims)
        let signingInput = "\(NoiseEncoding.encodeBase64URL(headerData)).\(NoiseEncoding.encodeBase64URL(payloadData))"
        let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
    }
}
