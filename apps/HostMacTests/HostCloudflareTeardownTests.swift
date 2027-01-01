import AppKit
import CoreProtocol
import CryptoNoise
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

    @Test("A quit gives its reason to a phone on a tunnel [control:host-cf-quit-reason]")
    func quitGivesItsReasonToAPhoneOnATunnel() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://amber-fox-42.trycloudflare.com"])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let phone = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        try await runQuickTunnelPairAttempt(
            controller: controller,
            client: phone,
            endpoint: DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true),
            offer: controller.beginPairing(mode: .qrCode),
            approve: true
        )
        let hello = HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
        try await phone.sendFrame(WireFrame(channel: .control, payload: ControlMessage.hello(hello).encode()))
        try await waitUntilMain { controller.activeSessionWelcomeSent }

        await controller.shutdownForTermination()

        var reasons: [RevokeSessionReason] = []
        while let frame = try? await phone.receiveFrame() {
            if frame.channel == .control, case let .revokeSession(reason) = try ControlMessage.decode(frame.payload) {
                reasons.append(reason)
            }
        }
        #expect(reasons == [.hostQuit])
        await phone.close()
    }

    @Test("A quit waits for the cleanup of a sign-in, but not forever [control:host-cf-quit-cleanup]", arguments: [
        (cleanup: Duration.milliseconds(30), isCancelledFirst: false, isClean: true),
        (cleanup: Duration.milliseconds(30), isCancelledFirst: true, isClean: true),
        (cleanup: Duration.seconds(30), isCancelledFirst: false, isClean: false)
    ])
    func quitWaitsForTheCleanupOfASignIn(cleanup: Duration, isCancelledFirst: Bool, isClean: Bool) async throws {
        let provisioner = SlowCleanupProvisioner(cleanup: cleanup)
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: HostCloudflareConfigStore(backend: InMemoryHostCFKeychain()),
            provisioner: provisioner
        )
        controller.waits.teardown = isClean ? .milliseconds(750) : .milliseconds(100)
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

    @Test("A quit waits for each sign-in that still cleans up [control:host-cf-quit-retry]")
    func quitWaitsForEachSignInThatStillCleansUp() async throws {
        let provisioner = SlowCleanupProvisioner(cleanup: .milliseconds(60), nextCleanup: .zero)
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: HostCloudflareConfigStore(backend: InMemoryHostCFKeychain()),
            provisioner: provisioner
        )
        try await controller.startHosting(port: 0)
        let first = Task { await controller.signInToCloudflare(loopbackPort: 0) }
        for await _ in provisioner.started {
            break
        }
        controller.cancelCloudflareSignIn()
        let second = Task { await controller.signInToCloudflare(loopbackPort: 0) }
        try await Task.sleep(for: .milliseconds(20))
        await controller.shutdownForTermination()
        #expect(provisioner.running == 0)
        first.cancel()
        second.cancel()
    }

    @Test(
        "When the network returns, only a tunnel that failed starts again [control:host-cf-network-return]",
        arguments: [false, true]
    )
    func networkReturnRestartsOnlyAFailedTunnel(tunnelFailed: Bool) async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeSignInController(
            runner: runner,
            configStore: makeStoreWithASavedTunnel(),
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .failure(.signInCancelled))
        )
        let (paths, network) = AsyncStream<NetworkPathSnapshot>.makeStream()
        controller.saveSharingOn()
        await controller.startManagingSharing(networkPaths: ScriptedNetworkPaths(paths: paths))
        await controller.beginSharingSetupWork(.pairing)
        try await waitUntilMain { controller.cloudflareState.activeRoute != nil }
        await controller.stopCloudflareTunnel()
        if tunnelFailed {
            controller.cloudflareState.signInState = .failed(.tunnelStartFailed)
        }

        network.yield(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
        try await waitUntilMain { !controller.sharing.hasNetwork }
        network.yield(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
        try await waitUntilMain { controller.sharing.hasNetwork }
        if tunnelFailed {
            try await waitUntilMain { runner.launches.count == 2 }
        } else {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(runner.launches.count == (tunnelFailed ? 2 : 1))
        await controller.shutdownForTermination()
    }

    @Test("A tunnel that the owner turned off stays off at the next start [control:host-cf-tunnel-stays-off]")
    func tunnelThatTheOwnerTurnedOffStaysOff() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeSignInController(
            runner: runner,
            configStore: makeStoreWithASavedTunnel(),
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .failure(.signInCancelled))
        )
        try await controller.startHosting(port: 0)
        await controller.turnTunnelOff()
        await controller.stopHosting()

        try await controller.startHosting(port: 0)
        let launchesAfterTheNextStart = runner.launches.count
        await controller.startSavedCloudflareTunnel()

        #expect(launchesAfterTheNextStart == 1)
        #expect(runner.launches.count == 2)
        await controller.shutdownForTermination()
    }

    @Test("The launch removes an abandoned sign-in folder [control:host-cf-launch-sweep]")
    func launchRemovesAnAbandonedSignInFolder() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "vetro-launch-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let abandoned = root.appending(path: "vetro-cf-signin-\(UUID().uuidString)")
        for folder in [abandoned, root.appending(path: "vetro-cf-signin-notes")] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("secret".utf8).write(to: folder.appending(path: "cert.pem"))
        }
        let delegate = HostApplicationDelegate()
        delegate.environment = [:]
        delegate.signInFolderParent = root

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        try await waitUntilMain { !files.fileExists(atPath: abandoned.path) }

        #expect(try files.contentsOfDirectory(atPath: root.path) == ["vetro-cf-signin-notes"])
    }

    private func makeStoreWithASavedTunnel() throws -> HostCloudflareConfigStore {
        let credentials = try CloudflareTunnelCredentials(
            accountTag: "acct-network",
            tunnelSecret: Data(repeating: 0x71, count: 32).base64EncodedString(),
            tunnelID: "44444444-5555-6666-7777-888888888888"
        )
        let store = HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
        try store.save(
            config: HostCloudflareNamedConfig(
                hostname: "studio-mac-vetro.example.com",
                loopbackPort: 0,
                accessTeamDomain: "",
                accessAudience: "",
                accessAllowedEmails: [],
                tunnelID: credentials.tunnelID,
                tunnelName: "studio-mac-vetro",
                zoneName: "example.com",
                authKind: .localCredentials
            ),
            localCredentials: credentials
        )
        return store
    }

    private func startTunnel(on controller: HostSessionController) async throws {
        try await controller.startHosting(port: 0)
        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "mac.example.com",
            tunnelToken: sampleTunnelToken("teardown"),
            loopbackPort: 0,
            accessPolicy: nil
        )
    }
}

private final class SlowCleanupProvisioner: CloudflaredSignInProvisioning {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let cleanups: Mutex<[Duration]>
    private let nextCleanup: Duration
    private let cleanState = Mutex(false)
    private let runningCount = Mutex(0)

    init(cleanup: Duration, nextCleanup: Duration? = nil) {
        cleanups = Mutex([cleanup])
        self.nextCleanup = nextCleanup ?? cleanup
        (started, startedContinuation) = AsyncStream.makeStream()
    }

    var isClean: Bool {
        cleanState.withLock { $0 }
    }

    var running: Int {
        runningCount.withLock { $0 }
    }

    func signInAndProvision(
        preferredSubdomain _: CloudflareTunnelName,
        onSignInURL _: @escaping @Sendable (URL) async -> Void,
        onPhaseChange _: @escaping @Sendable (CloudflareSignInState) async -> Void
    ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
        let cleanup = cleanups.withLock { $0.popLast() } ?? nextCleanup
        runningCount.withLock { $0 += 1 }
        defer { runningCount.withLock { $0 -= 1 } }
        startedContinuation.yield()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(2))
        }
        let slowEnd = Task { try? await Task.sleep(for: cleanup) }
        await slowEnd.value
        cleanState.withLock { $0 = true }
        throw .signInCancelled
    }
}

private struct ScriptedNetworkPaths: NetworkPathMonitoring {
    let paths: AsyncStream<NetworkPathSnapshot>

    func updates() -> AsyncStream<NetworkPathSnapshot> {
        paths
    }
}
