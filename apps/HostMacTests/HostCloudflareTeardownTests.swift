import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@MainActor
@Suite("Host Cloudflare stop and quit", .serialized, .timeLimit(.minutes(1)))
struct HostCloudflareTeardownTests {
    @Test(
        "A stop closes each phone connection while cloudflared still ends [control:host-cf-stop-order]",
        arguments: [false, true]
    )
    func stopClosesEachPhoneConnectionWhileCloudflaredStillEnds(stopsHost: Bool) async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await startTunnel(on: controller)
        let tunnelServer = try #require(controller.dualWebSocketServer)
        let localServer = try #require(controller.server)
        let gate = HostTestPauseGate()
        try await runner.waitForLastHandle().setTerminateHook { await gate.pauseOnce() }

        let stop = Task {
            if stopsHost {
                await controller.stopHosting()
            } else {
                await controller.stopCloudflareTunnel()
            }
        }
        await gate.waitUntilPaused()
        try await waitUntilMain { await tunnelServer.boundPort == nil }
        if stopsHost {
            try await waitUntilMain { await localServer.boundPort == nil }
        }
        await gate.release()
        await stop.value
        await controller.stopHosting()
    }

    @Test("A quit stops cloudflared before the slow steps of a Session [control:host-cf-quit-order]")
    func quitStopsCloudflaredBeforeTheSlowSteps() async throws {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let captureSource = StubDisplayCaptureSource(displays: [display])
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner, captureSource: captureSource)
        try await startTunnel(on: controller)
        let stoppedAt = Mutex<ContinuousClock.Instant?>(nil)
        try await runner.waitForLastHandle().setTerminateHook { stoppedAt.withLock { $0 = .now } }
        await captureSource.armNextStopCaptureGate()

        let startedAt = ContinuousClock.now
        await controller.shutdownForTermination()
        let stopped = try #require(stoppedAt.withLock { $0 })
        #expect(stopped - startedAt < .milliseconds(75))
        await captureSource.releaseStopCaptureGate()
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

    private func startTunnel(on controller: HostSessionController) async throws {
        try await controller.startHosting(port: 0)
        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "mac.example.com",
            tunnelToken: "token",
            loopbackPort: 0,
            accessPolicy: nil
        )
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
