import CryptoKit
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Dual-WSS Probe Loopback Hardening", .serialized, .timeLimit(.minutes(1)))
struct DualWebSocketProbeHardeningTests {
    @Test(
        "Loopback Dual-WSS URLSession disables proxy lookup and unused storage [control:cf-loopback-probe-hardening]"
    )
    func loopbackSessionDisablesProxyAndUnusedStorage() {
        let loopbackConfig = ClientDualWebSocketTransport.makeURLSessionConfiguration(
            timeoutSeconds: 5.0,
            isLoopback: true
        )
        #expect(loopbackConfig.connectionProxyDictionary != nil)
        #expect(loopbackConfig.connectionProxyDictionary?.isEmpty == true)
        #expect(loopbackConfig.urlCache == nil)
        #expect(loopbackConfig.httpCookieStorage == nil)
        #expect(loopbackConfig.urlCredentialStorage == nil)
        #expect(!loopbackConfig.waitsForConnectivity)

        let remoteConfig = ClientDualWebSocketTransport.makeURLSessionConfiguration(
            timeoutSeconds: 5.0,
            isLoopback: false
        )
        #expect(remoteConfig.connectionProxyDictionary == nil)
        #expect(remoteConfig.urlCache == nil)
        #expect(remoteConfig.httpCookieStorage == nil)
        #expect(remoteConfig.urlCredentialStorage == nil)
        #expect(!remoteConfig.waitsForConnectivity)
    }

    @Test("Recorded HTTP 401 and 403 rejections beat concurrent probe deadline timeouts")
    func recordedHTTPRejectionBeatsProbeDeadlineTimeout() {
        let unauthorizedDelegate = DualWebSocketSessionDelegate(isQuickTunnel: false)
        unauthorizedDelegate.recordStatus(401, forTaskID: 7)
        let unauthorizedError = unauthorizedDelegate.recordedFailure(fallback: .requestTimedOut)
        if case .cloudflareAccessUnauthorized = unauthorizedError {} else {
            Issue.record("expected cloudflareAccessUnauthorized instead of \(unauthorizedError)")
        }

        let forbiddenDelegate = DualWebSocketSessionDelegate(isQuickTunnel: false)
        forbiddenDelegate.recordStatus(403, forTaskID: 9)
        let forbiddenError = forbiddenDelegate.recordedFailure(fallback: .requestTimedOut)
        if case .cloudflareAccessForbidden = forbiddenError {} else {
            Issue.record("expected cloudflareAccessForbidden instead of \(forbiddenError)")
        }

        let idleDelegate = DualWebSocketSessionDelegate(isQuickTunnel: false)
        #expect(idleDelegate.recordedFailure(fallback: .requestTimedOut) == .requestTimedOut)

        let mixedLaneDelegate = DualWebSocketSessionDelegate(isQuickTunnel: false)
        mixedLaneDelegate.recordStatus(101, forTaskID: 1)
        mixedLaneDelegate.recordStatus(401, forTaskID: 2)
        let mixedError = mixedLaneDelegate.recordedFailure(fallback: .requestTimedOut)
        if case .cloudflareAccessUnauthorized = mixedError {} else {
            Issue.record("expected cloudflareAccessUnauthorized after 101 on control lane, got \(mixedError)")
        }
    }

    @Test("Final HTTP response send uses full write budget before starting short drain deadline")
    func finalPayloadSendCompletesBeforeShortDrainDeadlineStarts() async {
        struct ProbeState {
            var abortedDuringSend = false
            var sendCompleted = false
            var drainStarted = false
            var abortCount = 0
            var drainContinuation: CheckedContinuation<Void, Never>?
        }
        let state = Mutex(ProbeState())

        await LoopbackWebSocketStream.sendFinalPayloadAndDrain(
            sendTimeoutSeconds: 2.0,
            drainTimeoutSeconds: 0.02,
            abort: {
                let pending: CheckedContinuation<Void, Never>? = state.withLock { current in
                    if !current.sendCompleted {
                        current.abortedDuringSend = true
                    }
                    current.abortCount += 1
                    let continuation = current.drainContinuation
                    current.drainContinuation = nil
                    return continuation
                }
                pending?.resume()
            },
            send: {
                try await Task.sleep(for: .milliseconds(80))
                state.withLock { $0.sendCompleted = true }
            },
            drain: {
                await withCheckedContinuation { continuation in
                    let shouldResume = state.withLock { current -> Bool in
                        current.drainStarted = true
                        if current.abortCount > 0 {
                            return true
                        }
                        current.drainContinuation = continuation
                        return false
                    }
                    if shouldResume {
                        continuation.resume()
                    }
                }
            }
        )

        let snapshot = state.withLock {
            ($0.abortedDuringSend, $0.sendCompleted, $0.drainStarted, $0.abortCount)
        }
        #expect(!snapshot.0)
        #expect(snapshot.1)
        #expect(snapshot.2)
        #expect(snapshot.3 == 1)
    }

    @Test("HTTP 401 upgrade rejection delivers full response and clean TCP FIN without reset")
    func upgradeRejectionSendsCleanFINWithoutReset() async throws {
        let fixture = try makeProbeHardeningES256Fixture(kid: "probe-fin-1")
        let validator = try makeProbeHardeningValidator(fixture: fixture)
        let server = HostDualWebSocketServer(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore(),
            routeMode: .namedTunnel(accessValidator: validator)
        )
        let port = try await server.listen(port: 0)
        do {
            for _ in 0 ..< 10 {
                let outcome = try await readRawHTTPUpgradeRejection(port: port)
                #expect(outcome.responseText.hasPrefix("HTTP/1.1 401 Unauthorized\r\n"))
                #expect(outcome.sawCleanEOF)
                #expect(outcome.socketError == nil)
            }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    @Test("Repeated Access-protected loopback probes report 401 and recover with JWT cleanly")
    func repeatedAccessProtectedLoopbackProbesPassWithoutTimeouts() async throws {
        let fixture = try makeProbeHardeningES256Fixture(kid: "probe-repeat-1")
        let validator = try makeProbeHardeningValidator(fixture: fixture)
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let server = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            routeMode: .namedTunnel(accessValidator: validator),
            clock: { 1_800_000_000 }
        )
        let port = try await server.listen(port: 0)
        let jwt = try fixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let unauthEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .none)
        let authEndpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .accessJWT(jwt))
        #expect(unauthEndpoint.isLoopback)

        do {
            for _ in 0 ..< 25 {
                let unauthClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
                do {
                    _ = try await unauthClient.probe(
                        endpoint: unauthEndpoint,
                        hostPublicKey: hostKey.publicKey,
                        timeoutSeconds: 5.0
                    )
                    Issue.record("expected cloudflareAccessUnauthorized without JWT")
                } catch {
                    if case .cloudflareAccessUnauthorized = error {} else {
                        Issue.record("expected cloudflareAccessUnauthorized, got \(error)")
                    }
                }
                let authClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
                let result = try await authClient.probe(
                    endpoint: authEndpoint,
                    hostPublicKey: hostKey.publicKey,
                    timeoutSeconds: 5.0
                )
                #expect(result.latencyMs >= 1)
            }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }
}

private struct RawHTTPRejectionOutcome: Sendable {
    let responseText: String
    let sawCleanEOF: Bool
    let socketError: String?
}

private func readRawHTTPUpgradeRejection(port: UInt16) async throws -> RawHTTPRejectionOutcome {
    let nwPort = try #require(NWEndpoint.Port(rawValue: port))
    let connection = NWConnection(host: .ipv4(.loopback), port: nwPort, using: .tcp)
    let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.raw401")
    defer { connection.cancel() }

    try await waitUntilConnectionReady(connection, queue: queue)
    let wsKey = Data(repeating: 0x42, count: 16).base64EncodedString()
    let request = [
        "GET /v1/ws/control HTTP/1.1",
        "Host: 127.0.0.1:\(port)",
        "Upgrade: websocket",
        "Connection: Upgrade",
        "Sec-WebSocket-Key: \(wsKey)",
        "Sec-WebSocket-Version: 13",
        "",
        ""
    ].joined(separator: "\r\n")
    try await sendRawTCP(Data(request.utf8), on: connection)

    var collected = Data()
    var sawCleanEOF = false
    var socketError: String?
    while true {
        let chunk = await receiveRawTCPChunk(on: connection)
        if let data = chunk.data, !data.isEmpty {
            collected.append(data)
        }
        if let error = chunk.error {
            socketError = "\(error)"
            break
        }
        if chunk.isComplete {
            sawCleanEOF = true
            break
        }
    }
    return RawHTTPRejectionOutcome(
        responseText: String(bytes: collected, encoding: .utf8) ?? "",
        sawCleanEOF: sawCleanEOF,
        socketError: socketError
    )
}

private struct RawTCPChunk: Sendable {
    let data: Data?
    let isComplete: Bool
    let error: NWError?
}

private func sendRawTCP(_ data: Data, on connection: NWConnection) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        connection.send(content: data, completion: .contentProcessed { error in
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume(returning: ())
            }
        })
    }
}

private func receiveRawTCPChunk(on connection: NWConnection) async -> RawTCPChunk {
    await withCheckedContinuation { continuation in
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
            continuation.resume(returning: RawTCPChunk(data: data, isComplete: isComplete, error: error))
        }
    }
}

private struct ProbeHardeningStaticJWKSFetcher: CloudflareJWKSFetcher {
    let data: Data
    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        data
    }
}

private struct ProbeHardeningES256Fixture {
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

private func makeProbeHardeningES256Fixture(kid: String) throws -> ProbeHardeningES256Fixture {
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
    return ProbeHardeningES256Fixture(jwk: jwk) { claims in
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: claims)
        let signingInput = "\(NoiseEncoding.encodeBase64URL(headerData)).\(NoiseEncoding.encodeBase64URL(payloadData))"
        let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
    }
}

private func makeProbeHardeningValidator(
    fixture: ProbeHardeningES256Fixture
) throws -> CloudflareAccessJWKSValidator {
    let jwksData = try JSONSerialization.data(withJSONObject: ["keys": [fixture.jwk]])
    let policy = CloudflareAccessPolicy(
        teamDomain: "comonad.cloudflareaccess.com",
        requiredAudience: "vetro-aud",
        allowedEmails: ["owner@comonad.co.uk"]
    )
    return try CloudflareAccessJWKSValidator(
        policy: policy,
        fetcher: ProbeHardeningStaticJWKSFetcher(data: jwksData),
        clock: { 1_800_000_000 }
    )
}
