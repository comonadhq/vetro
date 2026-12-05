import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Failover Frames Before the Welcome")
struct ClientFailoverWelcomeFramesTests {
    @Test("A failover dial keeps only the first media frames that arrive before the Welcome")
    func failoverDialKeepsOnlyTheFirstFramesBeforeTheWelcome() async throws {
        let hostKey = NoisePrivateKey()
        let limit = ClientRouteDialer.maxFramesBeforeWelcome
        let framesBeforeWelcome = try (0 ..< limit + 3).map { sequence in
            try TestVideoEncoderHelper.makeVideoWireFrame(
                surfaceRevision: 1,
                sequence: UInt64(sequence),
                isKeyframe: sequence == 0
            )
        }
        let dialer = ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["192.168.1.30:54321": .succeed(welcomeHost: "Studio Mac")],
                    inboundFrames: framesBeforeWelcome
                )
            },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in 4 },
            dualWSSCheckProber: nil,
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { host in [host] },
            tailnetDialEndpoint: { QuicDialEndpoint.vetroRelay(of: $0) },
            cloudflareAuthProvider: { _ in .none }
        )
        let context = FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.publicKey.hexString,
                endpoints: ["lan://192.168.1.30:54321"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: nil
            ),
            hostKey: hostKey.publicKey,
            discoveredHosts: [],
            config: FailoverConfiguration(
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.20,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            ),
            isValid: { true },
            hostAllowance: { .personal },
            onAttemptingRoute: { _ in }
        )

        let outcome = await dialer.runFailoverCycle(context: context)

        guard case let .connected(session) = outcome else {
            Issue.record("Expected the LAN candidate to connect, got \(outcome)")
            return
        }
        #expect(session.framesBeforeWelcome == Array(framesBeforeWelcome.prefix(limit)))
    }
}
