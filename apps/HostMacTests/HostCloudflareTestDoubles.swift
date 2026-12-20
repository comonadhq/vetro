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
func makeHostCFController(
    runner: StubHostCloudflaredRunner,
    peerStore: InMemoryPeerStore = InMemoryPeerStore(),
    configStore: HostCloudflareConfigStore? = nil,
    jwk: [String: String]? = nil,
    clock: @escaping HostQuicServer.Clock = { 1_800_000_000 },
    onBitrate: (@Sendable (Int) -> Void)? = nil
) throws -> HostSessionController {
    let jwksData = try JSONSerialization.data(withJSONObject: ["keys": jwk.map { [$0] } ?? []])
    return try HostSessionController(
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
        displayBoundsResolver: { _ in .defaultBounds },
        lanAddressResolver: { "192.168.1.44" },
        tailnetSettings: makeIsolatedHostTailnetSettings(),
        cloudflaredSupervisor: makeStubCloudflaredSupervisor(runner: runner, clock: clock),
        cloudflareConfigStore: configStore,
        cloudflareJWKSFetcher: StaticHostJWKSFetcher(data: jwksData),
        clock: clock
    )
}

@MainActor
func waitUntil(
    attempts: Int = 100,
    condition: @MainActor () -> Bool
) async throws {
    for _ in 0 ..< attempts {
        if condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Timed out waiting for HostSessionController condition")
}

@MainActor
func assertWelcomeAndProfile(
    client: ClientDualWebSocketTransport,
    controller: HostSessionController,
    lastBitrate: () -> Int?
) async throws {
    let helloPayload = try ControlMessage.hello(HelloPayload(deviceName: "Alex iPhone", supportsHEVC: true)).encode()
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
func runQuickTunnelPairAttempt(
    controller: HostSessionController,
    client: ClientDualWebSocketTransport,
    endpoint: DualWebSocketEndpoint,
    offer: ActivePairingOffer,
    approve: Bool
) async throws {
    let hostPublicKey = try #require(controller.hostPublicKey)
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
    let attemptID = try #require(controller.cloudflareState.pendingQuickTunnelApproval?.attemptID)
    if approve {
        controller.approveQuickTunnelPairing(attemptID: attemptID)
        _ = try await task.value
    } else {
        controller.denyQuickTunnelPairing(attemptID: attemptID)
        await #expect(throws: NetworkAdapterError.quickTunnelApprovalDenied) {
            _ = try await task.value
        }
    }
}

@MainActor
func waitUntilQuickApprovalVisible(on controller: HostSessionController) async throws {
    for _ in 0 ..< 100 {
        if controller.cloudflareState.pendingQuickTunnelApproval != nil {
            return
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Timed out waiting for Quick Tunnel approval prompt")
}

final class InMemoryHostCFKeychain: KeychainRecordBackend, Sendable {
    private let entries = Mutex<[String: Data]>([:])

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        entries.withLock { $0["\(service)::\(account)"] }
    }

    func writeData(
        _ data: Data,
        service: String,
        account: String,
        accessibleAfterFirstUnlock _: Bool
    ) throws(NetworkAdapterError) {
        entries.withLock { $0["\(service)::\(account)"] = data }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        entries.withLock { _ = $0.removeValue(forKey: "\(service)::\(account)") }
    }
}

struct StaticHostJWKSFetcher: CloudflareJWKSFetcher {
    let data: Data
    func fetchJWKS(from _: URL) async throws(NetworkAdapterError) -> Data {
        data
    }
}

struct HostJWKFixture {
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

func makeHostES256Fixture(kid: String) throws -> HostJWKFixture {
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

struct StaticBinaryProvider: CloudflaredBinaryProviding {
    func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
        URL(fileURLWithPath: "/usr/bin/true")
    }
}

final class StubHostCloudflaredHandle: CloudflaredProcessHandle {
    private struct HandleState {
        var terminated = false
        var exited = false
        var status: Int32 = 0
        var waiter: CheckedContinuation<Int32, Never>?
        var terminateHook: (@Sendable () async -> Void)?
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

    func setTerminateHook(_ hook: (@Sendable () async -> Void)?) {
        state.withLock { $0.terminateHook = hook }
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
        let hook = state.withLock { $0.terminateHook }
        if let hook {
            await hook()
        }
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

final class StubHostCloudflaredRunner: CloudflaredProcessRunning {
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

actor HostTestPauseGate {
    private var paused = false
    private var released = false
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pauseOnce() async {
        guard !paused, !released else { return }
        paused = true
        pausedWaiter?.resume()
        pausedWaiter = nil
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiter = continuation
            }
        }
    }

    func waitUntilPaused() async {
        if paused || released {
            return
        }
        await withCheckedContinuation { pausedWaiter = $0 }
    }

    func release() {
        released = true
        pausedWaiter?.resume()
        pausedWaiter = nil
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

func makeStubCloudflaredSupervisor(
    runner: StubHostCloudflaredRunner,
    clock: @escaping CloudflaredSupervisor.Clock = { 1_800_000_000 },
    pollIntervalSeconds: TimeInterval = 0.02
) -> CloudflaredSupervisor {
    CloudflaredSupervisor(
        binaryProvider: StaticBinaryProvider(),
        processRunner: runner,
        clock: clock,
        quickTunnelPollIntervalSeconds: pollIntervalSeconds
    )
}

final class HostSyncClockGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var armed = false
    private var entered = false
    private var released = false

    func armOnce() {
        condition.lock()
        armed = true
        entered = false
        released = false
        condition.unlock()
    }

    func tick() -> Int64 {
        condition.lock()
        if armed {
            armed = false
            entered = true
            condition.broadcast()
            let deadline = Date().addingTimeInterval(2.0)
            while !released, Date() < deadline {
                condition.wait(until: deadline)
            }
        }
        condition.unlock()
        return 1_800_000_000
    }

    func waitUntilEntered(timeout: Date) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while !entered, Date() < timeout {
            condition.wait(until: timeout)
        }
        return entered
    }

    func release() {
        condition.lock()
        released = true
        condition.broadcast()
        condition.unlock()
    }
}

@MainActor
func stopCloudflareDuringPausedTeardown(
    controller: HostSessionController,
    gate: HostTestPauseGate
) async throws {
    let stopCompleted = Mutex(false)
    var stopTask: Task<Void, Never>?
    let outcome: Result<Void, any Error>
    do {
        try await withTaskCancellationHandler {
            await gate.waitUntilPaused()
            try Task.checkCancellation()
            let startEpoch = controller.cloudflareEpoch
            stopTask = Task { @MainActor in
                await controller.stopCloudflareTunnel()
                stopCompleted.withLock { $0 = true }
            }
            try await waitUntilMain { controller.cloudflareEpoch > startEpoch }
            #expect(stopCompleted.withLock { $0 } == false)
        } onCancel: {
            Task { await gate.release() }
        }
        outcome = .success(())
    } catch {
        outcome = .failure(error)
    }
    await gate.release()
    await stopTask?.value
    try outcome.get()
}

@MainActor
func expectCancelledPausedTeardownStopExitsCleanly(controller: HostSessionController) async throws {
    let gate = HostTestPauseGate()
    await gate.release()
    await gate.waitUntilPaused()

    let epochBefore = controller.cloudflareEpoch
    let cancelledGate = HostTestPauseGate()
    let task = Task { @MainActor in
        withUnsafeCurrentTask { $0?.cancel() }
        try await stopCloudflareDuringPausedTeardown(controller: controller, gate: cancelledGate)
    }
    await #expect(throws: CancellationError.self) {
        try await task.value
    }
    #expect(controller.cloudflareEpoch == epochBefore)
}
