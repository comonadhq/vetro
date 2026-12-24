import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@MainActor
@Suite("Host Cloudflare stop and quit", .serialized, .timeLimit(.minutes(1)))
struct HostCloudflareTeardownTests {
    @Test("A stop closes the phone connection while cloudflared still ends [control:host-cf-stop-order]")
    func stopClosesThePhoneConnectionWhileCloudflaredStillEnds() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "mac.example.com",
            tunnelToken: "token",
            loopbackPort: 0,
            accessPolicy: nil
        )
        let server = try #require(controller.dualWebSocketServer)
        #expect(await server.boundPort != nil)
        let gate = HostTestPauseGate()
        try await runner.waitForLastHandle().setTerminateHook { await gate.pauseOnce() }

        let stop = Task { await controller.stopCloudflareTunnel() }
        await gate.waitUntilPaused()
        try await waitUntilMain { await server.boundPort == nil }
        await gate.release()
        await stop.value
        await controller.stopHosting()
    }
}
