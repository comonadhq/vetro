import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("The routes of a quick action")
struct QuickActionRouteTests {
    @Test("A quick action tries the next route when another Mac answers [control:quick-action-another-mac]")
    func quickActionLeavesAnotherMac() async throws {
        let recorder = FallbackAttemptRecorder()
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in QuicDialEndpoint(host: "100.80.0.10", port: 54321) },
            sendQUIC: { request, host, _ throws(NetworkAdapterError) in
                recorder.recordAttempt(host)
                guard host == "100.80.0.10" else {
                    throw .noise(.authenticationFailed)
                }
                return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .cloudflareAccessUnauthorized("no sign-in") }
        )
        let lan = TransportRoute.localNetwork(host: "192.168.1.20", port: 51234)
        let tailnet = try TransportRoute.tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
        let key = NoisePrivateKey().publicKey

        let both = await client.sendPowerAction(.lock, routes: [lan, tailnet], hostPublicKey: key)
        let onlyTheWrongMac = await client.sendPowerAction(.lock, routes: [lan], hostPublicKey: key)
        let withCloudflare = await client.sendPowerAction(
            .lock,
            routes: [lan, .cloudflareNamedTunnel(hostname: "mac.example.com")],
            hostPublicKey: key
        )

        guard case .completed = both else {
            Issue.record("Expected an answer of the right Mac, got \(both)")
            return
        }
        #expect(onlyTheWrongMac == .authFailed(.hostIdentityMismatch))
        #expect(withCloudflare == .authFailed(.cloudflareAccessSignInRequired))
        #expect(recorder.attempted == ["192.168.1.20", "100.80.0.10", "192.168.1.20", "192.168.1.20"])
    }

    @Test(
        "A Mac that cannot read its paired devices says so in a quick action [control:quick-action-devices-unreadable]"
    )
    func unreadableDevicesHaveTheirOwnCause() async {
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in nil },
            sendQUIC: { _, _, _ throws(NetworkAdapterError) in throw .peerPersistenceFailed("raw") },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let outcome = await client.sendPowerAction(
            .lock,
            routes: [
                .localNetwork(host: "192.168.1.20", port: 51234),
                .cloudflareNamedTunnel(hostname: "mac.example.com")
            ],
            hostPublicKey: NoisePrivateKey().publicKey
        )
        #expect(outcome == .unreachable(.pairedDevicesUnreadable))
    }

    @Test("A cause on the phone wins over a route with no answer [control:quick-action-phone-cause]")
    func causeOnThePhoneWins() async throws {
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in nil },
            sendQUIC: { _, _, _ throws(NetworkAdapterError) in throw .requestTimedOut },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let outcome = try await client.sendPowerAction(
            .lock,
            routes: [
                .localNetwork(host: "192.168.1.20", port: 51234),
                .tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
            ],
            hostPublicKey: NoisePrivateKey().publicKey
        )
        #expect(outcome == .unreachable(.tailnetNodeNotRunning))
    }

    @Test("A quick action goes one time to the address that answers [control:first-answer-quick-action]")
    func silentLocalAddressCostsNoTime() async throws {
        let begin = ContinuousClock.now
        let (outcome, attempts) = try await lock(localAnswer: nil, isTailscaleOn: true)

        #expect(ContinuousClock.now - begin < .seconds(4))
        #expect(attempts == [Self.tailscale])
        #expect(outcome.isCompleted)
    }

    @Test("A slow local address still gets the request when Tailscale fails [control:first-answer-quick-slow]")
    func slowLocalAddressStillCounts() async throws {
        let (outcome, attempts) = try await lock(localAnswer: .milliseconds(700), isTailscaleOn: false)

        #expect(attempts == [Self.tailscale, Self.local])
        #expect(outcome.isCompleted)
    }

    @Test("A quick action keeps the reason of the real Mac [control:first-answer-quick-reason]", arguments: [
        (
            NetworkAdapterError.protocolViolation(.unsupportedProtocolVersion(3)),
            ShortPowerActionOutcome.protocolVersionMismatch(3)
        ),
        (.peerPersistenceFailed("devices"), .unreachable(.pairedDevicesUnreadable))
    ])
    func reasonOfTheMacStays(refusal: NetworkAdapterError, wanted: ShortPowerActionOutcome) async throws {
        let (outcome, attempts) = try await lock(localAnswer: .zero, isTailscaleOn: true, refusal: refusal)

        #expect(attempts == [Self.local])
        #expect(outcome == wanted)
    }

    private static let local = "192.168.1.20"
    private static let tailscale = "100.80.0.10"

    private func lock(
        localAnswer: Duration?,
        isTailscaleOn: Bool,
        refusal: NetworkAdapterError? = nil
    ) async throws -> (ShortPowerActionOutcome, [String]) {
        let recorder = FallbackAttemptRecorder()
        let endpoint: TailnetDialEndpointResolver = { _ in QuicDialEndpoint(host: Self.tailscale, port: 54321) }
        let client = ShortPowerActionClient(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: endpoint,
            addressCheck: ConnectionCheckEngine(
                hostAddressResolver: { [$0] },
                tailnetDialEndpoint: endpoint,
                probeQUIC: { host, _, _, _ throws(NetworkAdapterError) in
                    guard host == Self.local else {
                        return 1
                    }
                    do {
                        try await Task.sleep(for: localAnswer ?? .seconds(5))
                    } catch {
                        throw .connectionClosed
                    }
                    if localAnswer == nil {
                        throw .requestTimedOut
                    }
                    if let refusal {
                        throw refusal
                    }
                    return 1
                }
            ),
            sendQUIC: { request, host, _ throws(NetworkAdapterError) in
                recorder.recordAttempt(host)
                if let refusal {
                    throw refusal
                }
                if host == Self.tailscale, !isTailscaleOn {
                    throw .connectionFailed("closed")
                }
                return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in throw .connectionClosed }
        )
        let outcome = try await client.sendPowerAction(
            .lock,
            routes: [
                .localNetwork(host: Self.local, port: 51234),
                .tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
            ],
            hostPublicKey: NoisePrivateKey().publicKey
        )
        return (outcome, recorder.attempted)
    }
}

private extension ShortPowerActionOutcome {
    var isCompleted: Bool {
        if case .completed = self { true } else { false }
    }
}
