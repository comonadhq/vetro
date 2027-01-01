import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("The dial of a line for words", .timeLimit(.minutes(1)))
struct WordLineDialTests {
    @Test(
        "A Tailscale path that comes too late holds no dial, also to an older Mac [control:word-late-path]",
        arguments: [true, false]
    )
    func latePathHoldsNoDial(isOlderMac: Bool) async throws {
        let late = Duration.seconds(5)
        let client = WordLineClient(
            dialer: Self.dialer(pathAfter: isOlderMac ? .zero : late),
            olderMacs: Self.dialer(pathAfter: late)
        )
        let clock = ContinuousClock()
        let start = clock.now
        let answer = try await client.open(
            routes: [.tailnet(TailnetRoute(magicDNSName: "mac-vetro.tail1a2b3.ts.net"))],
            hostPublicKey: NoisePrivateKey().publicKey,
            timeoutSeconds: 0.15
        )
        #expect(clock.now - start < .seconds(2))
        guard case .refused(.noAnswer) = answer else {
            Issue.record("A late path gave \(answer)")
            return
        }
    }

    @Test("The check of each address waits no longer for a late Tailscale path [control:word-late-path-check]")
    func latePathHoldsNoCheck() async throws {
        let engine = ConnectionCheckEngine(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in
                try? await Task.sleep(for: .seconds(5))
                return QuicDialEndpoint(host: "127.0.0.1", port: 1)
            },
            probeQUIC: { _, _, _, _ throws(NetworkAdapterError) in throw .requestTimedOut }
        )
        let clock = ContinuousClock()
        let start = clock.now
        let result = try await engine.diagnoseRoute(
            .tailnet(TailnetRoute(magicDNSName: "mac-vetro.tail1a2b3.ts.net")),
            hostPublicKey: NoisePrivateKey().publicKey,
            timeoutSeconds: 0.15
        )
        #expect(clock.now - start < .seconds(2))
        guard case .unreachable = result.status else {
            Issue.record("A late path gave \(result.status)")
            return
        }
    }

    private static func dialer<Reply>(pathAfter wait: Duration) -> ShortRequestDialer<Reply> {
        ShortRequestDialer(
            hostAddressResolver: { [$0] },
            tailnetDialEndpoint: { _ in
                try? await Task.sleep(for: wait)
                return QuicDialEndpoint(host: "127.0.0.1", port: 1)
            },
            cloudflareAuthProvider: { _ in .none },
            sendQUIC: { _, _, _ throws(NetworkAdapterError) in
                throw .noise(.authenticationFailed)
            },
            sendDualWSS: { _, _, _ throws(NetworkAdapterError) in
                throw .connectionClosed
            }
        )
    }
}
