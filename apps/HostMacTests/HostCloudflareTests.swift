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
            tunnelToken: "cf-secret-token",
            loopbackPort: 0,
            accessPolicy: policy
        )
        #expect(route == .cloudflareNamedTunnel(hostname: "mac.example.com"))
        #expect(try configStore.loadTunnelToken() == "cf-secret-token")
        #expect(try configStore.loadConfig()?.hostname == "mac.example.com")
        let launch = try #require(runner.launches.last)
        #expect(launch.environment["TUNNEL_TOKEN"] == "cf-secret-token")
        #expect(!launch.arguments.contains("cf-secret-token"))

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
        try await runQuickTunnelPairAttempt(
            controller: controller,
            clientKey: clientKey,
            endpoint: endpoint,
            offer: deniedOffer,
            approve: false
        )
        #expect(try await peerStore.loadPeers().isEmpty)

        let approvedOffer = try await controller.beginPairing(mode: .qrCode)
        try await runQuickTunnelPairAttempt(
            controller: controller,
            clientKey: clientKey,
            endpoint: endpoint,
            offer: approvedOffer,
            approve: true
        )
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
        controller.cloudflareState.tunnelTokenDraft = "cf-secret-token"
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
        #expect(controller.activeTransportKind == .cloudflareNamedTunnel)
    }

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
}

@MainActor
private func makeHostCFController(
    runner: StubHostCloudflaredRunner,
    peerStore: InMemoryPeerStore = InMemoryPeerStore(),
    configStore: HostCloudflareConfigStore? = nil,
    jwk: [String: String]? = nil,
    onBitrate: (@Sendable (Int) -> Void)? = nil
) throws -> HostSessionController {
    let jwksData = try JSONSerialization.data(withJSONObject: ["keys": jwk.map { [$0] } ?? []])
    return HostSessionController(
        hostStaticKey: NoisePrivateKey(),
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: peerStore,
        captureSource: StubDisplayCaptureSource(
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)]
        ),
        encoderFactory: { config throws(CaptureError) in
            onBitrate?(config.targetBitrateBps)
            return try VideoToolboxEncoder(configuration: config)
        },
        inputInjector: StubHIDInjector(),
        accessibilityChecker: StubAccessibilityChecker(trusted: true),
        screenRecordingChecker: StubScreenRecordingChecker(granted: true),
        lanAddressResolver: { "192.168.1.44" },
        cloudflaredSupervisor: makeStubCloudflaredSupervisor(runner: runner),
        cloudflareConfigStore: configStore,
        cloudflareJWKSFetcher: StaticHostJWKSFetcher(data: jwksData),
        clock: { 1_800_000_000 }
    )
}

@MainActor
private func assertWelcomeAndProfile(
    client: ClientDualWebSocketTransport,
    controller: HostSessionController,
    lastBitrate: () -> Int?
) async throws {
    let helloPayload = try ControlMessage.hello(
        protocolVersion: ControlMessage.currentProtocolVersion,
        deviceName: "Alex iPhone",
        supportsHEVC: true
    ).encode()
    try await client.sendFrame(WireFrame(channel: .control, payload: helloPayload))
    let welcomeFrame = try await client.receiveFrame()
    let welcome = try ControlMessage.decode(welcomeFrame.payload)
    if case .welcome = welcome {} else {
        Issue.record("Expected welcome control frame, got \(welcome)")
    }
    #expect(controller.activeTransportKind == .cloudflareNamedTunnel)
    #expect(lastBitrate() == TransportProfile.cloudflareTunnel.initialBitrateBps)
}

@MainActor
private func runQuickTunnelPairAttempt(
    controller: HostSessionController,
    clientKey: NoisePrivateKey,
    endpoint: DualWebSocketEndpoint,
    offer: ActivePairingOffer,
    approve: Bool
) async throws {
    let hostPublicKey = try #require(controller.hostPublicKey)
    let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
    defer { Task { await client.close() } }
    let task = Task {
        try await client.pair(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            ticketID: offer.ticket.ticketID,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Quick Phone"
        )
    }
    try await waitUntilQuickApprovalVisible(on: controller)
    if approve {
        controller.approveQuickTunnelPairing()
        _ = try await task.value
    } else {
        controller.denyQuickTunnelPairing()
        await #expect(throws: NetworkAdapterError.quickTunnelApprovalDenied) {
            _ = try await task.value
        }
    }
}

@MainActor
private func waitUntilQuickApprovalVisible(on controller: HostSessionController) async throws {
    for _ in 0 ..< 100 {
        if controller.cloudflareState.pendingQuickTunnelApproval != nil {
            return
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Timed out waiting for Quick Tunnel approval prompt")
}

private final class InMemoryHostCFKeychain: KeychainRecordBackend, Sendable {
    private let entries = Mutex<[String: Data]>([:])

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        entries.withLock { $0["\(service)::\(account)"] }
    }

    func writeData(_ data: Data, service: String, account: String) throws(NetworkAdapterError) {
        entries.withLock { $0["\(service)::\(account)"] = data }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        entries.withLock { _ = $0.removeValue(forKey: "\(service)::\(account)") }
    }
}

private struct StaticHostJWKSFetcher: CloudflareJWKSFetcher {
    let data: Data
    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        data
    }
}

private struct HostJWKFixture {
    let jwk: [String: String]
    let signJWT: ([String: Any]) throws -> String

    func signOwnerJWT(email: String) throws -> String {
        try signJWT([
            "iss": "https://comonad.cloudflareaccess.com",
            "aud": ["vetro-aud"],
            "exp": 1_800_000_900,
            "email": email
        ])
    }
}

private func makeHostES256Fixture(kid: String) throws -> HostJWKFixture {
    let privateKey = P256.Signing.PrivateKey()
    let rawPub = privateKey.publicKey.rawRepresentation
    let jwk: [String: String] = [
        "kid": kid,
        "kty": "EC",
        "crv": "P-256",
        "alg": "ES256",
        "x": NoiseEncoding.encodeBase64URL(Data(rawPub.prefix(32))),
        "y": NoiseEncoding.encodeBase64URL(Data(rawPub.suffix(32)))
    ]
    return HostJWKFixture(jwk: jwk) { claims in
        let headerData = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"])
        let payloadData = try JSONSerialization.data(withJSONObject: claims)
        let signingInput = "\(NoiseEncoding.encodeBase64URL(headerData)).\(NoiseEncoding.encodeBase64URL(payloadData))"
        let sig = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        return "\(signingInput).\(NoiseEncoding.encodeBase64URL(sig))"
    }
}

private struct StaticBinaryProvider: CloudflaredBinaryProviding {
    func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
        URL(fileURLWithPath: "/usr/bin/true")
    }
}

private final class StubHostCloudflaredHandle: CloudflaredProcessHandle {
    private struct HandleState {
        var terminated = false
        var exited = false
        var status: Int32 = 0
        var waiter: CheckedContinuation<Int32, Never>?
    }

    let stderrLines: AsyncStream<String>
    private let stderrContinuation: AsyncStream<String>.Continuation
    private let state = Mutex<HandleState>(HandleState())

    init(lines: [String]) {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        stderrLines = stream
        stderrContinuation = continuation
        for line in lines {
            continuation.yield(line)
        }
    }

    var wasTerminated: Bool {
        state.withLock { $0.terminated }
    }

    func emit(_ line: String) {
        stderrContinuation.yield(line)
    }

    func finish() {
        stderrContinuation.finish()
    }

    func simulateExit(status: Int32) {
        stderrContinuation.finish()
        let waiter = state.withLock { current -> CheckedContinuation<Int32, Never>? in
            current.exited = true
            current.status = status
            let captured = current.waiter
            current.waiter = nil
            return captured
        }
        waiter?.resume(returning: status)
    }

    func terminate() async {
        stderrContinuation.finish()
        let waiter = state.withLock { current -> CheckedContinuation<Int32, Never>? in
            current.terminated = true
            current.exited = true
            current.status = 0
            let captured = current.waiter
            current.waiter = nil
            return captured
        }
        waiter?.resume(returning: 0)
    }

    func waitUntilExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            let immediate: Int32? = state.withLock { current in
                if current.exited {
                    return current.status
                }
                current.waiter = continuation
                return nil
            }
            if let immediate {
                continuation.resume(returning: immediate)
            }
        }
    }
}

private final class StubHostCloudflaredRunner: CloudflaredProcessRunning {
    private let recorded = Mutex<[CloudflaredProcessLaunch]>([])
    private let handles = Mutex<[StubHostCloudflaredHandle]>([])
    private let stderrLines: [String]

    init(stderrLines: [String]) {
        self.stderrLines = stderrLines
    }

    var launches: [CloudflaredProcessLaunch] {
        recorded.withLock { $0 }
    }

    func launch(_ request: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
        recorded.withLock { $0.append(request) }
        let handle = StubHostCloudflaredHandle(lines: stderrLines)
        handles.withLock { $0.append(handle) }
        return handle
    }

    func waitForLastHandle() async throws -> StubHostCloudflaredHandle {
        for _ in 0 ..< 100 {
            if let handle = handles.withLock({ $0.last }) {
                return handle
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NetworkAdapterError.connectionClosed
    }
}

private func makeStubCloudflaredSupervisor(runner: StubHostCloudflaredRunner) -> CloudflaredSupervisor {
    CloudflaredSupervisor(
        binaryProvider: StaticBinaryProvider(),
        processRunner: runner,
        clock: { 1_800_000_000 }
    )
}
