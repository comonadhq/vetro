import Foundation
import NetworkAdapters
import Synchronization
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

    @Test("A quit waits for the cleanup of a sign-in, but not forever [control:host-cf-quit-cleanup]", arguments: [
        (cleanup: Duration.milliseconds(100), isCancelledFirst: false, isClean: true),
        (cleanup: Duration.milliseconds(100), isCancelledFirst: true, isClean: true),
        (cleanup: Duration.seconds(30), isCancelledFirst: false, isClean: false)
    ])
    func quitWaitsForTheCleanupOfASignIn(cleanup: Duration, isCancelledFirst: Bool, isClean: Bool) async throws {
        let provisioner = SlowCleanupProvisioner(cleanup: cleanup)
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: HostCloudflareConfigStore(backend: InMemoryHostCFKeychain()),
            provisioner: provisioner
        )
        try await controller.startHosting(port: 0)
        let signIn = Task { await controller.signInToCloudflare(loopbackPort: 0) }
        for await _ in provisioner.started {
            break
        }

        if isCancelledFirst {
            controller.cancelCloudflareSignIn()
        }
        let startedAt = ContinuousClock.now
        await controller.shutdownForTermination()
        #expect(provisioner.isClean == isClean)
        #expect(ContinuousClock.now - startedAt < .seconds(2))
        signIn.cancel()
    }
}

private final class SlowCleanupProvisioner: CloudflaredSignInProvisioning {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let cleanup: Duration
    private let cleanState = Mutex(false)

    init(cleanup: Duration) {
        self.cleanup = cleanup
        (started, startedContinuation) = AsyncStream.makeStream()
    }

    var isClean: Bool {
        cleanState.withLock { $0 }
    }

    func signInAndProvision(
        preferredSubdomain _: CloudflareTunnelName,
        onSignInURL _: @escaping @Sendable (URL) async -> Void,
        onPhaseChange _: @escaping @Sendable (CloudflareSignInState) async -> Void
    ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
        startedContinuation.yield()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let slowEnd = Task { [cleanup] in try? await Task.sleep(for: cleanup) }
        await slowEnd.value
        cleanState.withLock { $0 = true }
        throw .signInCancelled
    }
}
