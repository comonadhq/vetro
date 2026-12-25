import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters
@testable import VetroHost

@MainActor
@Suite("Host Cloudflare Sign-In Concurrency and Policy Edge Cases", .serialized)
struct HostCloudflareSignInEdgeTests {
    @Test("Sign-in rejects an incomplete Access draft without starting the tunnel or saving empty Access fields")
    func signInRejectsIncompleteAccessDraftWithoutStartingOrSaving() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "aaaa1111-2222-3333-4444-555566667777",
            accountTag: "acct-s12",
            secretByte: 0x12
        )
        let provisioner = StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned))
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: provisioner
        )
        controller.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = ""

        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        #expect(provisioner.callCount == 0)
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.cloudflareState.signInState == .failed(.tunnelStartFailed))
        #expect(controller.errorMessage(in: .tunnel)?.contains("Audience") == true)
        #expect(try configStore.loadConfig() == nil)
        #expect(try configStore.loadLocalCredentials() == nil)
        #expect(runner.launches.isEmpty)

        controller.cloudflareState.accessTeamDomain = ""
        controller.cloudflareState.accessAudience = ""
        let gate = HostTestPauseGate()
        let gatedController = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: GatedProvisionedSignInProvisioner(gate: gate, result: provisioned)
        )
        let signInTask = Task { @MainActor in
            await gatedController.signInToCloudflare(loopbackPort: 0)
        }
        await gate.waitUntilPaused()
        gatedController.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        gatedController.cloudflareState.accessAudience = ""
        await gate.release()
        await signInTask.value
        defer { Task { await gatedController.stopHosting() } }

        #expect(gatedController.cloudflareState.activeRoute == nil)
        #expect(gatedController.cloudflareState.signInState == .failed(.tunnelStartFailed))
        #expect(gatedController.errorMessage(in: .tunnel)?.contains("Audience") == true)
        #expect(try configStore.loadConfig() == nil)
        #expect(runner.launches.isEmpty)
    }

    @Test("Cancelling browser sign-in does not tear down an active Quick Tunnel")
    func cancellingSignInDuringBrowserWaitPreservesActiveQuickTunnel() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(
            stderrLines: ["INF | https://s13-keep.trycloudflare.com |"]
        )
        let gate = HostTestPauseGate()
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: BlockingCloudflaredSignInProvisioner(gate: gate)
        )
        try await controller.startHosting()
        defer { Task { await controller.stopHosting() } }

        let signInTask = Task { @MainActor in
            await controller.signInToCloudflare(loopbackPort: 0)
        }
        await gate.waitUntilPaused()

        let quickRoute = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let quickServer = controller.dualWebSocketServer
        #expect(quickRoute == .cloudflareQuickTunnel(hostname: "s13-keep.trycloudflare.com"))
        #expect(controller.cloudflareState.isQuickTunnelEnabled)

        controller.cancelCloudflareSignIn()
        await gate.release()
        await signInTask.value
        try await Task.sleep(for: .milliseconds(30))

        #expect(controller.cloudflareState.signInState == .signedOut)
        #expect(controller.cloudflareState.isQuickTunnelEnabled)
        #expect(controller.cloudflareState.activeRoute == quickRoute)
        #expect(controller.dualWebSocketServer === quickServer)
    }

    @Test("Overlapping Start Tunnel calls keep the newer running state and Sign Out / Access controls")
    func overlappingSavedTunnelStartsKeepRunningStateOfNewestStart() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let gate = HostTestPauseGate()
        let supervisor = CloudflaredSupervisor(
            binaryProvider: FirstCallGatedBinaryProvider(gate: gate),
            processRunner: runner,
            clock: { 1_800_000_000 }
        )
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "bbbb2222-3333-4444-5555-666677778888",
            accountTag: "acct-s14",
            secretByte: 0x14
        )
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            supervisor: supervisor
        )
        try await controller.startHosting()
        defer { Task { await controller.stopHosting() } }

        let savedConfig = HostCloudflareNamedConfig(
            hostname: provisioned.hostname,
            loopbackPort: 0,
            tunnelID: provisioned.tunnelID,
            tunnelName: provisioned.tunnelName,
            zoneName: provisioned.zoneName,
            authKind: .localCredentials
        )
        try configStore.save(config: savedConfig, localCredentials: provisioned.credentials)
        controller.loadSavedCloudflareDraft()

        let firstStart = Task { @MainActor in
            await controller.startSavedCloudflareTunnel(loopbackPort: 0)
        }
        await gate.waitUntilPaused()

        await controller.startSavedCloudflareTunnel(loopbackPort: 0)
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: provisioned.hostname))
        let expectedSummary = try #require(savedConfig.managedTunnelSummary)
        #expect(controller.cloudflareState.signInState == .running(expectedSummary))

        await gate.release()
        await firstStart.value

        #expect(controller.cloudflareState.signInState == .running(expectedSummary))
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: provisioned.hostname))
        #expect(controller.errorMessage(in: .tunnel) == nil)
        let rendered = try visibleText(
            of: VStack(spacing: 8) { HostCloudflareSectionView(controller: controller) }.frame(width: 640),
            expecting: ["Sign Out", "Protect With Cloudflare Access"]
        )
        #expect(rendered.contains("Sign Out"))
        #expect(rendered.contains("Protect With Cloudflare Access"))
    }

    @Test("Failing older sign-in cleanup never overwrites a newer browser sign-in attempt")
    func failingOlderSignInCleanupNeverOverwritesNewerBrowserSignIn() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let failGate = HostTestPauseGate()
        let secondSignInGate = HostTestPauseGate()
        let supervisor = CloudflaredSupervisor(
            binaryProvider: FailingGatedBinaryProvider(gate: failGate),
            processRunner: runner,
            clock: { 1_800_000_000 }
        )
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "cccc3333-4444-5555-6666-777788889999",
            accountTag: "acct-s14b",
            secretByte: 0x41
        )
        let secondURL = try #require(URL(string: "https://dash.cloudflare.com/argotunnel?attempt=2"))
        let provisioner = TwoAttemptSignInProvisioner(
            firstResult: provisioned,
            secondURL: secondURL,
            secondGate: secondSignInGate
        )
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: provisioner,
            supervisor: supervisor
        )
        try await controller.startHosting()
        defer { Task { await controller.stopHosting() } }

        let firstSignIn = Task { @MainActor in
            await controller.signInToCloudflare(loopbackPort: 0)
        }
        await failGate.waitUntilPaused()
        let activeWS = try #require(controller.dualWebSocketServer)
        let arbiter = try #require(controller.sessionArbiter)
        let closeGate = HostTestPauseGate()
        _ = await arbiter.trackAcceptedChannel(
            BlockingCloseWireChannel(gate: closeGate),
            listenerID: activeWS.listenerID
        )

        await failGate.release()
        await closeGate.waitUntilPaused()

        let secondSignIn = Task { @MainActor in
            await controller.signInToCloudflare(loopbackPort: 0)
        }
        await secondSignInGate.waitUntilPaused()
        await closeGate.release()
        await firstSignIn.value

        #expect(controller.cloudflareState.signInState == .awaitingBrowserSignIn(signInURL: secondURL))
        #expect(controller.errorMessage(in: .tunnel) == nil)
        controller.cancelCloudflareSignIn()
        await secondSignInGate.release()
        await secondSignIn.value
    }

    @Test("Start Tunnel transitions to failed and shows Retry when startHosting throws")
    func startSavedTunnelSetsFailedAndShowsRetryWhenStartHostingFails() async throws {
        let tunnelKeychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: tunnelKeychain)
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "dddd4444-5555-6666-7777-888899990000",
            accountTag: "acct-s16",
            secretByte: 0x16
        )
        let savedConfig = HostCloudflareNamedConfig(
            hostname: provisioned.hostname,
            loopbackPort: 0,
            tunnelID: provisioned.tunnelID,
            tunnelName: provisioned.tunnelName,
            zoneName: provisioned.zoneName,
            authKind: .localCredentials
        )
        try configStore.save(config: savedConfig, localCredentials: provisioned.credentials)

        let failingIdentityKeychain = RecordingCFKeychainBackend()
        failingIdentityKeychain.setFailOnWrite(true)
        let controller = try HostSessionController(
            hostStaticKey: nil,
            identityStore: HostIdentityStore(backend: failingIdentityKeychain),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(
                displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)]
            ),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            lanAddressResolver: { "192.168.1.40" },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            cloudflareConfigStore: configStore,
            clock: { 1_800_000_000 }
        )

        #expect(!controller.isHosting)
        await controller.startSavedCloudflareTunnel(loopbackPort: 0)

        #expect(controller.cloudflareState.signInState == .failed(.tunnelStartFailed))
        let rendered = try visibleText(
            of: VStack(spacing: 8) { HostCloudflareSectionView(controller: controller) }.frame(width: 640),
            expecting: ["Retry"]
        )
        #expect(rendered.contains("Retry"))
    }

    @Test("Stopping hosting while Cloudflare sign-in is in progress resets sign-in state to signedOut")
    func stoppingHostingDuringInProgressSignInResetsSignInState() async throws {
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let gate = HostTestPauseGate()
        let controller = try makeSignInController(
            runner: runner,
            configStore: configStore,
            provisioner: BlockingCloudflaredSignInProvisioner(gate: gate)
        )
        try await controller.startHosting()

        let signInTask = Task { @MainActor in
            await controller.signInToCloudflare(loopbackPort: 0)
        }
        await gate.waitUntilPaused()
        #expect(controller.cloudflareState.signInState == .awaitingBrowserSignIn(signInURL: nil))

        await controller.stopHosting()
        await gate.release()
        await signInTask.value

        #expect(controller.cloudflareState.signInState == .signedOut)
    }
}

extension HostCloudflareSignInEdgeTests {
    @Test("Applying Access policy preserves a newer session admitted while setRouteMode is in flight")
    func applyAccessPolicyPreservesSessionConnectedUnderNewPolicy() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "c1-session")
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "eeee5555-6666-7777-8888-999900001111",
            accountTag: "acct-c1",
            secretByte: 0x21
        )
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            jwk: jwkFixture.jwk
        )
        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        let wsServer = try #require(controller.dualWebSocketServer)
        let (enteredPolicy, enteredCont) = AsyncStream<Void>.makeStream()
        let (releasePolicy, releaseCont) = AsyncStream<Void>.makeStream()
        await wsServer.setPolicyInvalidationHook {
            enteredCont.yield(())
            enteredCont.finish()
            for await _ in releasePolicy {
                break
            }
        }

        controller.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "vetro-aud"
        let applyTask = Task { @MainActor in
            try await controller.applyCloudflareAccessPolicy()
        }
        for await _ in enteredPolicy {
            break
        }

        let newSessionID = UUID()
        var machine = SessionStateMachine()
        try machine.completeHandshake(peerID: "peer-new", inputEnabled: true)
        let newSession = AuthenticatedPeerSession(
            sessionID: newSessionID,
            peerID: "peer-new",
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "123456",
            wasNewlyPaired: false,
            sessionState: machine,
            transportKind: .cloudflareNamedTunnel
        )
        await controller.handleSessionEvent(.connected(newSession))
        #expect(controller.activeSessionID == newSessionID)

        releaseCont.yield(())
        releaseCont.finish()
        try await applyTask.value

        #expect(controller.activeSessionID == newSessionID)
    }

    @Test("Overlapping Access applies reject the superseded apply before persisting stale policy")
    func overlappingAccessAppliesPersistOnlyNewestSnapshot() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "c2-overlap")
        let keychain = RecordingCFKeychainBackend()
        let configStore = HostCloudflareConfigStore(backend: keychain)
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "ffff6666-7777-8888-9999-000011112222",
            accountTag: "acct-c2",
            secretByte: 0x22
        )
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            jwk: jwkFixture.jwk
        )
        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        let wsServer = try #require(controller.dualWebSocketServer)
        let hookCalls = Mutex<Int>(0)
        let (firstEntered, firstEnteredCont) = AsyncStream<Void>.makeStream()
        let (releaseFirst, releaseFirstCont) = AsyncStream<Void>.makeStream()
        await wsServer.setPolicyInvalidationHook {
            let count = hookCalls.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 1 {
                firstEnteredCont.yield(())
                firstEnteredCont.finish()
                for await _ in releaseFirst {
                    break
                }
            }
        }

        controller.cloudflareState.accessTeamDomain = "team-a.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "aud-a"
        let applyA = Task { @MainActor in
            try await controller.applyCloudflareAccessPolicy()
        }
        for await _ in firstEntered {
            break
        }

        controller.cloudflareState.accessTeamDomain = "team-b.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = "aud-b"
        try await controller.applyCloudflareAccessPolicy()

        releaseFirstCont.yield(())
        releaseFirstCont.finish()
        await #expect(throws: NetworkAdapterError.self) {
            try await applyA.value
        }

        let persisted = try #require(try configStore.loadConfig())
        #expect(persisted.accessTeamDomain == "team-b.cloudflareaccess.com")
        #expect(persisted.accessAudience == "aud-b")
    }

    @Test("Sign Out does not clear Keychain or running state when a newer tunnel starts during stop")
    func confirmSignOutDoesNotClearCredentialsIfNewTunnelStartsDuringStop() async throws {
        let configStore = HostCloudflareConfigStore(backend: RecordingCFKeychainBackend())
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "1111aaaa-2222-3333-4444-5555bbbb6666", accountTag: "acct-signout-race", secretByte: 0x31
        )
        let controller = try makeSignInController(
            runner: StubHostCloudflaredRunner(stderrLines: []),
            configStore: configStore,
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned))
        )
        await controller.signInToCloudflare(loopbackPort: 0)
        defer { Task { await controller.stopHosting() } }

        let activeWS = try #require(controller.dualWebSocketServer)
        let arbiter = try #require(controller.sessionArbiter)
        let closeGate = HostTestPauseGate()
        let channel = BlockingCloseWireChannel(gate: closeGate)
        _ = await arbiter.trackAcceptedChannel(channel, listenerID: activeWS.listenerID)

        let signOutTask = Task { @MainActor in await controller.confirmCloudflareSignOut() }
        await closeGate.waitUntilPaused()
        await controller.startSavedCloudflareTunnel(loopbackPort: 0)
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: provisioned.hostname))
        await closeGate.release()
        await signOutTask.value

        #expect(try configStore.loadLocalCredentials() != nil)
        #expect(try configStore.loadConfig() != nil)
        #expect(controller.cloudflareState.savedLocalTunnelSummary != nil)
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: provisioned.hostname))
        if case .running = controller.cloudflareState.signInState {} else {
            Issue.record("Expected newer tunnel start to stay in .running state after superseded Sign Out")
        }
    }

    @Test("Enabling Quick Tunnel during provisioned startup clears sign-in progress and keeps Quick Tunnel running")
    func quickTunnelSupersedingProvisionedStartClearsProvisioningState() async throws {
        let gate = HostTestPauseGate()
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF | https://superseded-quick.trycloudflare.com |"])
        let supervisor = CloudflaredSupervisor(
            binaryProvider: FirstCallGatedBinaryProvider(gate: gate),
            processRunner: runner,
            clock: { 1_800_000_000 }
        )
        let provisioned = try makeSampleProvisionedTunnel(
            tunnelID: "2222bbbb-3333-4444-5555-6666cccc7777", accountTag: "acct-superseded", secretByte: 0x39
        )
        let controller = try makeSignInController(
            runner: runner,
            configStore: HostCloudflareConfigStore(backend: RecordingCFKeychainBackend()),
            provisioner: StubCloudflaredSignInProvisioner(signInURL: nil, result: .success(provisioned)),
            supervisor: supervisor
        )
        defer { Task { await controller.stopHosting() } }
        let signInTask = Task { @MainActor in await controller.signInToCloudflare(loopbackPort: 0) }
        await gate.waitUntilPaused()
        #expect(controller.cloudflareState.signInState == .provisioningTunnel)

        let quickRoute = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        await gate.release()
        await signInTask.value

        #expect(controller.cloudflareState.signInState == .signedOut)
        #expect(controller.cloudflareState.isQuickTunnelEnabled)
        #expect(controller.cloudflareState.activeRoute == quickRoute)
    }
}
