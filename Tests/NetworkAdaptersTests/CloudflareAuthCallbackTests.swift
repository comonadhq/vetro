import CryptoNoise
import Foundation
import Network
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Cloudflare sign-in callback of the Host", .serialized, .timeLimit(.minutes(1)))
struct CloudflareAuthCallbackTests {
    enum PolicyMoment: CaseIterable {
        case duringTheChange
        case afterTheChange
    }

    @Test(
        "A policy change during the token check gives no redirect [control:cf-callback-policy-change]",
        .loopbackNetwork,
        arguments: PolicyMoment.allCases
    )
    func policyChangeDuringTheTokenCheckGivesNoRedirect(moment: PolicyMoment) async throws {
        let rig = try await AuthCallbackRig()
        let answer = Task { try await rig.answer() }
        try await rig.keyGate.waitUntilEntered()

        let changeGate = FrameStallGate()
        if moment == .duringTheChange {
            await rig.server.setPolicyInvalidationHook { await changeGate.enterAndBlock() }
        }
        let nextValidator = try makeIntegrationAccessValidator(fixture: makeIntegrationES256Fixture(kid: "next"))
        let change = Task { await rig.server.setRouteMode(.namedTunnel(accessValidator: nextValidator)) }
        if moment == .duringTheChange {
            try await changeGate.waitUntilEntered()
        } else {
            await change.value
        }
        await rig.keyGate.release()
        #expect(try await answer.value.isEmpty)
        await changeGate.release()
        await change.value
        await rig.server.stop()
    }

    @Test("A stop during the token check closes the connection at once [control:cf-callback-stop]", .loopbackNetwork)
    func stopDuringTheTokenCheckClosesTheConnection() async throws {
        let rig = try await AuthCallbackRig()
        let answer = Task { try await rig.answer() }
        try await rig.keyGate.waitUntilEntered()
        await rig.server.stop()

        let release = Task {
            try await Task.sleep(for: .seconds(2))
            await rig.keyGate.release()
        }
        let startedAt = ContinuousClock.now
        #expect(try await answer.value.isEmpty)
        #expect(ContinuousClock.now - startedAt < .seconds(1))
        release.cancel()
        await rig.keyGate.release()
    }

    @Test(
        "A request that is no page load gets no redirect [control:cf-callback-page-load]",
        .loopbackNetwork,
        arguments: ["iframe", "image", "empty"]
    )
    func requestThatIsNoPageLoadGetsNoRedirect(destination: String) async throws {
        let rig = try await AuthCallbackRig()
        await rig.keyGate.release()
        let answer = try await rig.answer(headers: ["Sec-Fetch-Site: cross-site", "Sec-Fetch-Dest: \(destination)"])
        #expect(answer.hasPrefix("HTTP/1.1 403 Forbidden"))
        #expect(!answer.contains("cf_authorization"))
        await rig.server.stop()
    }

    @Test("The return from the login page of another site gets the redirect", .loopbackNetwork)
    func returnFromTheLoginPageGetsTheRedirect() async throws {
        let rig = try await AuthCallbackRig()
        await rig.keyGate.release()
        let answer = try await rig.answer(headers: [
            "Sec-Fetch-Site: cross-site",
            "Sec-Fetch-Mode: navigate",
            "Sec-Fetch-Dest: document"
        ])
        #expect(answer.hasPrefix("HTTP/1.1 302 Found"))
        #expect(answer.contains("vetro://cf-access-callback#cf_authorization=\(rig.token)&nonce=\(rig.nonce)"))
        await rig.server.stop()
    }

    @Test("A failed key request gives a 503 with no detail [control:cf-callback-503]", .loopbackNetwork)
    func failedKeyRequestGivesNoDetail() async throws {
        let rig = try await AuthCallbackRig(keyFailure: .cloudflareJWKSUnavailable("private detail"))
        await rig.keyGate.release()
        let answer = try await rig.answer()
        #expect(answer.hasPrefix("HTTP/1.1 503 Service Unavailable"))
        #expect(answer.hasSuffix("Cloudflare Access unavailable"))
        await rig.server.stop()
    }
}

private struct GatedKeyFetcher: CloudflareJWKSFetcher {
    let gate: FrameStallGate
    let keys: Data
    let failure: NetworkAdapterError?

    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        await gate.enterAndBlock()
        if let failure {
            throw failure
        }
        return keys
    }
}

private struct AuthCallbackRig {
    let keyGate = FrameStallGate()
    let nonce = "nonce-0123456789abcdef"
    let token: String
    let server: HostDualWebSocketServer
    let port: UInt16

    init(keyFailure: NetworkAdapterError? = nil) async throws {
        let fixture = try makeIntegrationES256Fixture(kid: "callback")
        token = try fixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let validator = try CloudflareAccessJWKSValidator(
            policy: CloudflareAccessPolicy(
                teamDomain: "comonad.cloudflareaccess.com",
                requiredAudience: "vetro-aud",
                allowedEmails: ["owner@comonad.co.uk"]
            ),
            fetcher: GatedKeyFetcher(
                gate: keyGate,
                keys: JSONSerialization.data(withJSONObject: ["keys": [fixture.jwk]]),
                failure: keyFailure
            ),
            clock: { 1_800_000_000 }
        )
        server = HostDualWebSocketServer(
            hostStaticKey: NoisePrivateKey(),
            peerStore: InMemoryPeerStore(),
            routeMode: .namedTunnel(accessValidator: validator)
        )
        port = try await server.listen(port: 0)
    }

    func answer(headers: [String] = []) async throws -> String {
        let nwPort = try #require(NWEndpoint.Port(rawValue: port))
        let connection = NWConnection(host: .ipv4(.loopback), port: nwPort, using: .tcp)
        defer { connection.cancel() }
        try await waitUntilConnectionReady(connection, queue: DispatchQueue(label: "test.cf.callback"))
        let request = [
            "GET /v1/auth/callback?redirect=vetro://cf-access-callback&nonce=\(nonce) HTTP/1.1",
            "Host: 127.0.0.1:\(port)",
            "Cf-Access-Jwt-Assertion: \(token)"
        ] + headers + ["", ""]
        try await sendRawTCP(Data(request.joined(separator: "\r\n").utf8), on: connection)
        var received = Data()
        while true {
            let chunk = await receiveRawTCPChunk(on: connection)
            received.append(chunk.data ?? Data())
            if chunk.isComplete || chunk.error != nil {
                return String(bytes: received, encoding: .utf8) ?? ""
            }
        }
    }
}
