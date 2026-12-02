import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("Client Failover Deadline, Suspended Close, and Keychain Persistence Regressions")
struct ClientFailoverEdgeRegressionTests {
    @Test("Multi-address QUIC probe shares one scheduled deadline so lower-priority route is not delayed")
    func multiAddressQuicProbeSharesSingleScheduledDeadline() async {
        let hostKey = NoisePrivateKey()
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://multi.local:54321", "ts://100.80.12.9:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        let probedHosts = Mutex<[String]>([])
        let dialer = ClientRouteDialer(
            clientDeviceName: "iPhone",
            transportFactory: { _ in
                ScriptedFailoverTransport(
                    behaviorByTarget: ["100.80.12.9:54321": .succeed(welcomeHost: "Studio Mac")]
                )
            },
            connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                probedHosts.withLock { $0.append(host) }
                if host == "100.80.12.9" {
                    return 4
                }
                try? await Task.sleep(for: .milliseconds(120))
                throw .connectionFailed("unreachable \(host)")
            },
            dualWSSCheckProber: nil,
            bonjourCheckProber: nil,
            dualWSSEndpointResolver: { route, auth throws(NetworkAdapterError) in
                try DualWebSocketEndpoint(route: route, auth: auth)
            },
            hostAddressResolver: { host in
                host == "multi.local" ? ["192.168.1.10", "192.168.1.11", "192.168.1.12"] : [host]
            },
            cloudflareAuthProvider: { _ in .none }
        )
        let context = FailoverCycleContext(
            identityKey: NoisePrivateKey(),
            record: record,
            hostKey: hostKey.publicKey,
            discoveredHosts: [],
            config: FailoverConfiguration(
                staggerDelay: .milliseconds(10),
                probeTimeoutSeconds: 0.20,
                connectTimeoutSeconds: 1.0,
                welcomeTimeoutSeconds: 1.0
            ),
            isValid: { true },
            canUseRemote: { true },
            onAttemptingRoute: { _ in }
        )
        let startedAt = ContinuousClock.now
        let outcome = await dialer.runFailoverCycle(context: context)
        let elapsed = ContinuousClock.now - startedAt
        guard case let .connected(session) = outcome else {
            Issue.record("Expected Tailscale fallback to connect promptly, got \(outcome)")
            return
        }
        #expect(session.route == .tailscaleDirect(host: "100.80.12.9", port: 54321))
        #expect(elapsed < .milliseconds(350))
        #expect(probedHosts.withLock { $0.filter { $0.hasPrefix("192.168.1.") }.count } <= 2)
    }
}
