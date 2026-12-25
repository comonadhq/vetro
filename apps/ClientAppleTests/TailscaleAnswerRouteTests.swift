import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

private let forgedAnswer = NetworkAdapterError.tailscalePeerDenied("forged")
private let failedRoute = NetworkAdapterError.unverifiedHandshakeRejection(.tailscalePeerDenied)

@Suite("An answer about Tailscale that came over the local network", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct TailscaleAnswerRouteTests {
    @Test("A pairing, a connection and the row do not ask for Tailscale [control:tailscale-answer-on-phone]")
    func localAnswerNamesNoTailscaleAccount() async throws {
        let transport = RecordingRouteTransport(failHosts: ["192.168.1.10": forgedAnswer, "192.168.1.21": forgedAnswer])

        await #expect(throws: ClientPairingError.unreached) {
            _ = try await QRScannerAdapter().pairHost(
                request: .qr(ClientPairingTests.payload(endpoints: ["lan://192.168.1.10:54321"])),
                context: ClientPairingTests.tailnetPairingContext(transport: transport)
            )
        }
        let harness = try await PlanHarness.make(mode: .selfBuilt, transport: transport)
        await #expect(throws: failedRoute) {
            try await harness.store.connect(to: harness.book)
        }
    }

    @Test(
        "A reconnection keeps the answer only as a failed route [control:tailscale-answer-reconnect]",
        arguments: [true, false]
    )
    func reconnectionKeepsAFailedRoute(probeFails: Bool) async {
        let hostKey = NoisePrivateKey().publicKey
        let dialer = ClientRouteDialer(
            clientDeviceName: "Alex iPhone",
            transportFactory: { _ in RecordingRouteTransport(failHosts: ["192.168.1.30": forgedAnswer]) },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                guard !probeFails else {
                    throw forgedAnswer
                }
                return 4
            },
            dualWSSCheckProber: nil,
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
            cloudflareAuthProvider: { _ in .none }
        )

        let outcome = await dialer.runFailoverCycle(context: FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.30:54321"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: nil
            ),
            hostKey: hostKey,
            discoveredHosts: [],
            config: makeFastFailoverConfig(maxCycles: 1),
            isValid: { true },
            onAttemptingRoute: { _ in }
        ))

        guard case let .failed(error) = outcome else {
            Issue.record("Expected a failed route, got \(outcome)")
            return
        }
        #expect(error as? NetworkAdapterError == failedRoute)
    }
}
