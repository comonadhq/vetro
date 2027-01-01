import CapturePipeline
import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import RateControl
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@MainActor
@Suite("Host Cloudflare Named Tunnel, Quick Tunnel, and Shared Arbiter", .serialized, .timeLimit(.minutes(1)))
struct HostCloudflareTests {
    @Test("Named Tunnel starts Dual-WSS, saves Keychain config, enforces JWKS [control:host-cf-named-tunnel]")
    func namedTunnelStartsDualWSSSavesConfigAndEnforcesJWKS() async throws {
        let jwkFixture = try makeHostES256Fixture(kid: "host-cf-1")
        let configStore = HostCloudflareConfigStore(backend: InMemoryHostCFKeychain())
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let capturedProfiles = Mutex<[Int]>([])
        let controller = try makeHostCFController(
            runner: runner,
            configStore: configStore,
            jwk: jwkFixture.jwk,
            onBitrate: { bps in capturedProfiles.withLock { $0.append(bps) } }
        )

        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "vetro-aud",
            allowedEmails: ["owner@comonad.co.uk"]
        )
        let route = try await controller.startCloudflareNamedTunnel(
            hostname: "mac.example.com",
            tunnelToken: sampleTunnelToken("cf"),
            loopbackPort: 0,
            accessPolicy: policy
        )
        #expect(route == .cloudflareNamedTunnel(hostname: "mac.example.com"))
        #expect(try configStore.loadTunnelToken() == sampleTunnelToken("cf"))
        #expect(try configStore.loadConfig()?.hostname == "mac.example.com")
        let launch = try #require(runner.launches.last)
        #expect(launch.environment["TUNNEL_TOKEN"] == sampleTunnelToken("cf"))
        #expect(!launch.arguments.contains(sampleTunnelToken("cf")))

        let offer = try await controller.beginPairing(mode: .qrCode)
        #expect(offer.advertisedRoutes.contains(.cloudflareNamedTunnel(hostname: "mac.example.com")))
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        defer { Task { await client.close() } }
        let unauthEndpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, auth: .none)
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await client.pair(
                endpoint: unauthEndpoint,
                hostPublicKey: hostPublicKey,
                ticketID: offer.ticket.ticketID,
                preSharedKey: offer.ticket.preSharedKey
            )
        }

        let validJWT = try jwkFixture.signOwnerJWT(email: "owner@comonad.co.uk")
        let authEndpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, auth: .accessJWT(validJWT))
        _ = try await client.pair(
            endpoint: authEndpoint,
            hostPublicKey: hostPublicKey,
            ticketID: offer.ticket.ticketID,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        try await assertWelcomeAndProfile(
            client: client,
            controller: controller,
            lastBitrate: { capturedProfiles.withLock { $0.last } }
        )
    }

    @Test("Quick Tunnel defaults off, requires Host approval for pairing, cleans up [control:host-cf-quick-tunnel]")
    func quickTunnelDefaultsOffRequiresApprovalAndCleansUp() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://amber-fox-42.trycloudflare.com"])
        let peerStore = InMemoryPeerStore()
        let controller = try makeHostCFController(runner: runner, peerStore: peerStore)
        #expect(!controller.cloudflareState.isQuickTunnelEnabled)
        #expect(controller.cloudflareState.activeRoute == nil)

        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let quickRoute = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        #expect(quickRoute == .cloudflareQuickTunnel(hostname: "amber-fox-42.trycloudflare.com"))
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true)
        let clientKey = NoisePrivateKey()

        let deniedOffer = try await controller.beginPairing(mode: .qrCode)
        #expect(deniedOffer.advertisedRoutes
            .contains(.cloudflareQuickTunnel(hostname: "amber-fox-42.trycloudflare.com")))
        let deniedClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await deniedClient.close() } }
        try await runQuickTunnelPairAttempt(
            controller: controller,
            client: deniedClient,
            endpoint: endpoint,
            offer: deniedOffer,
            approve: false
        )
        #expect(try await peerStore.loadPeers().isEmpty)

        let approvedOffer = try await controller.beginPairing(mode: .qrCode)
        let approvedClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await approvedClient.close() } }
        try await runQuickTunnelPairAttempt(
            controller: controller,
            client: approvedClient,
            endpoint: endpoint,
            offer: approvedOffer,
            approve: true
        )
        try await waitUntilMain { controller.activeSessionID != nil }
        #expect(controller.activeTransportKind == .cloudflareQuickTunnel)

        await controller.stopCloudflareTunnel()
        #expect(!controller.cloudflareState.isQuickTunnelEnabled)
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.activeSessionID == nil)
    }

    @Test("Blank allowedEmails permits Service Token JWTs and partial Access config fails closed")
    func blankAllowedEmailsPermitsServiceTokenAndPartialAccessFailsClosed() async throws {
        let config = HostCloudflareNamedConfig(
            hostname: "mac.example.com",
            accessTeamDomain: "comonad.cloudflareaccess.com",
            accessAudience: "vetro-aud",
            accessAllowedEmails: []
        )
        #expect(config.accessPolicy?.allowedEmails == nil)

        let jwkFixture = try makeHostES256Fixture(kid: "host-svc-1")
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner, jwk: jwkFixture.jwk)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        controller.cloudflareState.namedHostname = "mac.example.com"
        controller.cloudflareState.tunnelTokenDraft = sampleTunnelToken("cf")
        controller.cloudflareState.accessTeamDomain = "comonad.cloudflareaccess.com"
        controller.cloudflareState.accessAudience = ""
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await controller.startCloudflareNamedTunnel(loopbackPort: 0)
        }
        #expect(controller.cloudflareState.loopbackPort == nil)

        controller.cloudflareState.accessAudience = "vetro-aud"
        controller.cloudflareState.accessAllowedEmails = "   "
        _ = try await controller.startCloudflareNamedTunnel(loopbackPort: 0)
        let port = try #require(controller.cloudflareState.loopbackPort)
        let hostKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .qrCode)

        let serviceTokenJWT = try jwkFixture.signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["vetro-aud"],
            "exp": 1_800_000_900,
            "common_name": "service-token-client-id"
        ])
        let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: port, auth: .accessJWT(serviceTokenJWT))
        _ = try await client.pair(
            endpoint: endpoint,
            hostPublicKey: hostKey,
            ticketID: offer.ticket.ticketID,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Service Token iPad"
        )
        try await waitUntilMain { controller.activeSessionID != nil }
        #expect(controller.activeTransportKind == .cloudflareNamedTunnel)
    }
}

extension HostCloudflareTests {
    @Test("Stopping Hosting during Quick Tunnel startup terminates cloudflared and leaves no listener or route")
    func stopHostingDuringQuickStartupCleansUpResources() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)

        let quickTask = Task {
            try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        }
        let handle = try await runner.waitForLastHandle()
        await controller.stopHosting()
        handle.emit("INF https://leaked-fox.trycloudflare.com")
        handle.finish()

        await #expect(throws: NetworkAdapterError.self) {
            _ = try await quickTask.value
        }
        #expect(handle.wasTerminated)
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.cloudflareState.loopbackPort == nil)
        #expect(controller.dualWebSocketServer == nil)
    }

    @Test("Quick Tunnel expires while idle even during an active LAN session and cleans up route and listener")
    func quickTunnelExpiresIdleDuringActiveLANSession() async throws {
        let nowBox = Mutex<Int64>(1_800_000_000)
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://idle-fox.trycloudflare.com"])
        let peerStore = InMemoryPeerStore()
        let clientKey = NoisePrivateKey()
        try await peerStore.savePeer(
            PairedPeer(
                id: "lan-1",
                name: "LAN iPad",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 1_800_000_000
            )
        )
        let controller = try makeHostCFController(
            runner: runner,
            peerStore: peerStore,
            clock: { nowBox.withLock { $0 } }
        )
        controller.cloudflareState.quickTunnelGuard = QuickTunnelGuard(
            isEnabled: false,
            requiresHostApproval: true,
            maxIdleSeconds: 60
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let handle = try await runner.waitForLastHandle()
        let quicPort = try #require(controller.listeningPort)
        let hostKey = try #require(controller.hostPublicKey)

        let lanClient = ClientQuicTransport(clientStaticKey: clientKey)
        defer { Task { await lanClient.close() } }
        _ = try await lanClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey)
        try await waitUntilMain { controller.activeSessionID != nil }
        let lanSessionID = try #require(controller.activeSessionID)
        #expect(controller.activeTransportKind == .localNetwork)

        nowBox.withLock { $0 += 90 }
        try await waitUntilMain {
            controller.cloudflareState.activeRoute == nil
                && !controller.cloudflareState.isQuickTunnelEnabled
                && controller.dualWebSocketServer == nil
                && handle.wasTerminated
        }

        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(!controller.cloudflareState.isQuickTunnelEnabled)
        #expect(controller.dualWebSocketServer == nil)
        #expect(handle.wasTerminated)
        #expect(controller.activeSessionID == lanSessionID)
    }

    @Test("Unexpected cloudflared process exit clears route, stops listener, and omits dead route from pairing offers")
    func unexpectedCloudflaredExitClearsRouteAndStopsListener() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "mac.example.com",
            tunnelToken: sampleTunnelToken("cf"),
            loopbackPort: 0
        )
        let handle = try await runner.waitForLastHandle()
        #expect(controller.cloudflareState.activeRoute == .cloudflareNamedTunnel(hostname: "mac.example.com"))
        #expect(controller.dualWebSocketServer != nil)

        handle.simulateExit(status: 1)
        try await waitUntilMain {
            controller.lastErrorMessage != nil && controller.cloudflareState.activeRoute == nil
        }

        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.cloudflareState.loopbackPort == nil)
        #expect(controller.dualWebSocketServer == nil)
        #expect(controller.lastErrorMessage != nil)
        let offer = try await controller.beginPairing(mode: .qrCode)
        #expect(!offer.advertisedRoutes.contains(.cloudflareNamedTunnel(hostname: "mac.example.com")))
    }

    @Test("Disabling tunnel while a start is awaiting prior teardown prevents reopening")
    func disableDuringStartTeardownPreventsReopeningTunnel() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "first.example.com",
            tunnelToken: sampleTunnelToken("one"),
            loopbackPort: 0
        )
        let firstHandle = try await runner.waitForLastHandle()
        let gate = HostTestPauseGate()
        firstHandle.setTerminateHook {
            await gate.pauseOnce()
        }

        let startTask = Task {
            try await controller.startCloudflareNamedTunnel(
                hostname: "reopened.example.com",
                tunnelToken: sampleTunnelToken("two"),
                loopbackPort: 0
            )
        }
        do {
            try await stopCloudflareDuringPausedTeardown(controller: controller, gate: gate)
        } catch {
            _ = try? await startTask.value
            throw error
        }

        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await startTask.value
        }
        #expect(controller.cloudflareState.activeRoute == nil)
        #expect(controller.dualWebSocketServer == nil)
        #expect(runner.launches.count == 1)
    }

    @Test("Slow Quick Tunnel launch shares one authoritative idle deadline between supervisor and listener")
    func slowQuickTunnelLaunchUsesSingleAuthoritativeIdleDeadline() async throws {
        let nowBox = Mutex<Int64>(1_800_000_000)
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let peerStore = InMemoryPeerStore()
        let clientKey = NoisePrivateKey()
        try await peerStore.savePeer(
            PairedPeer(id: "q1", name: "Phone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        )
        let controller = try makeHostCFController(
            runner: runner,
            peerStore: peerStore,
            clock: { nowBox.withLock { $0 } }
        )
        controller.cloudflareState.quickTunnelGuard = QuickTunnelGuard(
            isEnabled: false,
            requiresHostApproval: true,
            maxIdleSeconds: 60
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        let startTask = Task {
            try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        }
        let handle = try await runner.waitForLastHandle()
        nowBox.withLock { $0 += 20 }
        handle.emit("INF https://slow-fox.trycloudflare.com")
        let route = try await startTask.value
        #expect(route == .cloudflareQuickTunnel(hostname: "slow-fox.trycloudflare.com"))
        #expect(controller.cloudflareState.quickTunnelExpiresAtUnixSeconds == 1_800_000_080)

        nowBox.withLock { $0 += 50 }
        try await Task.sleep(for: .milliseconds(40))
        #expect(controller.cloudflareState.activeRoute == route)

        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let hostKey = try #require(controller.hostPublicKey)
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        defer { Task { await client.close() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true)
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: hostKey)
        try await waitUntilMain { controller.activeSessionID != nil }
        #expect(controller.activeTransportKind == .cloudflareQuickTunnel)
    }

    @Test("Stale unexpected exit teardown never marks a replacement tunnel failed")
    func staleUnexpectedExitDoesNotOverwriteReplacementTunnelState() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: [])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        _ = try await controller.startCloudflareNamedTunnel(
            hostname: "old.example.com",
            tunnelToken: sampleTunnelToken("old"),
            loopbackPort: 0
        )
        let oldEpoch = controller.cloudflareEpoch
        let oldHandle = try await runner.waitForLastHandle()
        let gate = HostTestPauseGate()
        oldHandle.setTerminateHook {
            await gate.pauseOnce()
        }

        let exitTask = Task {
            await controller.handleCloudflaredUnexpectedExit(epoch: oldEpoch, status: 1)
        }
        await gate.waitUntilPaused()
        let replacementTask = Task {
            try await controller.startCloudflareNamedTunnel(
                hostname: "new.example.com",
                tunnelToken: sampleTunnelToken("new"),
                loopbackPort: 0
            )
        }
        try await Task.sleep(for: .milliseconds(20))
        await gate.release()

        let replacementRoute = try await replacementTask.value
        await exitTask.value
        #expect(replacementRoute == .cloudflareNamedTunnel(hostname: "new.example.com"))
        #expect(controller.cloudflareState.activeRoute == replacementRoute)
        #expect(controller.cloudflareState.statusSummary == "Named: new.example.com")
        #expect(controller.lastErrorMessage == nil)
    }

    @Test("Displaced Quick Tunnel connected handler never overwrites replacement metadata or input")
    func displacedQuickTunnelConnectedHandlerDoesNotOverwriteReplacementSession() async throws {
        let clockGate = HostSyncClockGate()
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://race-fox.trycloudflare.com"])
        let supervisor = makeStubCloudflaredSupervisor(
            runner: runner,
            clock: { clockGate.tick() },
            pollIntervalSeconds: 60.0
        )
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(
                displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)]
            ),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            cloudflaredSupervisor: supervisor,
            clock: { 1_800_000_000 }
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)

        let oldKey = NoisePrivateKey()
        let newKey = NoisePrivateKey()
        let oldSession = makeAuthenticatedPeerSession(
            peerID: "old-quick-peer", key: oldKey, sas: "111-222", transport: .cloudflareQuickTunnel
        )
        let newSession = makeAuthenticatedPeerSession(
            peerID: "new-lan-peer", key: newKey, sas: "999-888", transport: .localNetwork
        )

        clockGate.armOnce()
        let oldTask = Task { @MainActor in await controller.handleSessionEvent(.connected(oldSession)) }
        let entered = await Task.detached { clockGate.waitUntilEntered(timeout: Date().addingTimeInterval(2)) }.value
        #expect(entered)

        await controller.handleSessionEvent(.connected(newSession))
        await controller.inputEngine.setInputEnabled(true, forSession: newSession.sessionID)
        clockGate.release()
        await oldTask.value

        #expect(controller.activeSessionID == newSession.sessionID)
        #expect(controller.activePeerPublicKey == newKey.publicKey)
        #expect(controller.activeShortAuthenticationString == "999-888")
        try await controller.inputEngine.handleInput(
            .pointerMove(normalizedX: 0.5, normalizedY: 0.5),
            sessionID: newSession.sessionID,
            sessionPhase: .active(peerID: "new-lan-peer", inputEnabled: true, activeDisplayID: 1)
        )
        let injectedCount = await controller.inputEngine.injectedActionCount
        #expect(injectedCount == 1)
    }

    private func makeAuthenticatedPeerSession(
        peerID: String,
        key: NoisePrivateKey,
        sas: String,
        transport: PeerTransportKind
    ) -> AuthenticatedPeerSession {
        AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: peerID,
            peerPublicKey: key.publicKey,
            shortAuthenticationString: sas,
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: transport
        )
    }
}
