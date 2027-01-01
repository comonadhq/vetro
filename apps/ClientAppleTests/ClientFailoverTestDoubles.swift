import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

struct AvailableBiometricAuthPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

final class ScriptedNetworkPathMonitor: NetworkPathMonitoring, Sendable {
    private let continuation = Mutex<AsyncStream<NetworkPathSnapshot>.Continuation?>(nil)

    func updates() -> AsyncStream<NetworkPathSnapshot> {
        let (stream, cont) = AsyncStream<NetworkPathSnapshot>.makeStream(bufferingPolicy: .unbounded)
        continuation.withLock { $0 = cont }
        return stream
    }

    func emit(_ snapshot: NetworkPathSnapshot) {
        let cont = continuation.withLock { $0 }
        cont?.yield(snapshot)
    }
}

actor FailoverStepGate {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilEntered() async {
        if !entered {
            await withCheckedContinuation { enteredWaiter = $0 }
        }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

actor ScriptedFailoverTransport: ClientTransportSession {
    enum ConnectBehavior: Sendable {
        case succeed(welcomeHost: String, pauseWelcomeGate: FailoverStepGate? = nil)
        case succeedNoWelcome
        case fail(NetworkAdapterError)
        case failAfter(FailoverStepGate, NetworkAdapterError)
        case hangConnect
        case pauseConnect(gate: FailoverStepGate, welcomeHost: String)
    }

    private let behaviorByTarget: [String: ConnectBehavior]
    private let onDialTarget: (@Sendable (String) -> Void)?
    private let closeGate: FailoverStepGate?
    private(set) var dialedTargets: [String] = []
    private(set) var sentFrames: [WireFrame] = []
    private(set) var closed = false
    private var dropped = false
    private var activeBehavior: ConnectBehavior?
    private var deliveredWelcome = false
    private var inboundQueue: [WireFrame] = []
    private var receiveContinuation: CheckedContinuation<WireFrame, any Error>?

    init(
        behaviorByTarget: [String: ConnectBehavior],
        inboundFrames: [WireFrame] = [],
        closeGate: FailoverStepGate? = nil,
        onDialTarget: (@Sendable (String) -> Void)? = nil
    ) {
        self.behaviorByTarget = behaviorByTarget
        self.closeGate = closeGate
        self.onDialTarget = onDialTarget
        inboundQueue = inboundFrames
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        try await handleConnect(targetKey: "bonjour")
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await handleConnect(targetKey: "\(host):\(port)")
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        let limit = Task {
            try await Task.sleep(for: .seconds(timeoutSeconds))
            try Task.checkCancellation()
            receiveContinuation?.resume(throwing: NetworkAdapterError.requestTimedOut)
            receiveContinuation = nil
        }
        defer { limit.cancel() }
        return try await connect(host: host, port: port, hostPublicKey: hostPublicKey)
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        let key = dualWSSEndpoint.isQuickTunnel ? "cf-quick" : "cf-named"
        return try await handleConnect(targetKey: key)
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        guard !closed else {
            throw .connectionClosed
        }
        sentFrames.append(frame)
    }

    func enqueueInbound(_ frame: WireFrame) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: frame)
        } else {
            inboundQueue.append(frame)
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !inboundQueue.isEmpty {
            return inboundQueue.removeFirst()
        }
        if case let .succeed(welcomeHost, pauseGate) = activeBehavior, !deliveredWelcome {
            if let pauseGate {
                await pauseGate.enterAndWait()
            }
            guard !closed else {
                throw .connectionClosed
            }
            deliveredWelcome = true
            return try makeFailoverWelcomeFrame(hostName: welcomeHost)
        }
        if case let .pauseConnect(_, welcomeHost) = activeBehavior, !deliveredWelcome {
            guard !closed else {
                throw .connectionClosed
            }
            deliveredWelcome = true
            return try makeFailoverWelcomeFrame(hostName: welcomeHost)
        }
        if case .succeedNoWelcome = activeBehavior {
            return try await waitUntilClosedOrFrame()
        }
        return try await waitUntilClosedOrFrame()
    }

    func triggerDrop() {
        dropped = true
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }

    func close() async {
        if let closeGate {
            await closeGate.enterAndWait()
        }
        closed = true
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }

    private func handleConnect(targetKey: String) async throws(NetworkAdapterError) -> String {
        dialedTargets.append(targetKey)
        onDialTarget?(targetKey)
        let behavior = behaviorByTarget[targetKey] ?? .fail(.connectionFailed("Unconfigured target \(targetKey)"))
        activeBehavior = behavior
        switch behavior {
        case .succeed, .succeedNoWelcome:
            return "123-456"
        case let .fail(error):
            throw error
        case let .failAfter(gate, error):
            await gate.enterAndWait()
            throw error
        case .hangConnect:
            _ = try await waitUntilClosedOrFrame()
            throw .connectionClosed
        case let .pauseConnect(gate, _):
            await gate.enterAndWait()
            guard !closed else {
                throw .connectionClosed
            }
            return "123-456"
        }
    }

    private func waitUntilClosedOrFrame() async throws(NetworkAdapterError) -> WireFrame {
        guard !closed, !dropped else {
            throw .connectionClosed
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                if closed || dropped {
                    continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                } else if !inboundQueue.isEmpty {
                    continuation.resume(returning: inboundQueue.removeFirst())
                } else {
                    receiveContinuation = continuation
                }
            }
        } catch let error as NetworkAdapterError {
            throw error
        } catch {
            throw .connectionClosed
        }
    }
}

func makeFailoverWelcomeFrame(hostName: String) throws(NetworkAdapterError) -> WireFrame {
    do {
        let payload = try ControlMessage.welcome(
            WelcomePayload(
                hostName: hostName,
                displays: [DisplayDescriptor(id: 1, name: "Studio", width: 640, height: 360, scaleFactor: 2)],
                inputEnabled: true
            )
        ).encode()
        return try WireFrame(channel: .control, payload: payload)
    } catch {
        throw .protocolViolation(error)
    }
}

@MainActor
func waitUntilFailoverCondition(condition: @MainActor () async -> Bool) async throws {
    while await !condition() {
        do {
            try await Task.sleep(for: .milliseconds(2))
        } catch {
            Issue.record("The failover condition did not hold before the suite time limit cancelled the test")
            throw error
        }
    }
}

final class AtomicBox<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) {
        mutex = Mutex(value)
    }

    func get() -> Value {
        mutex.withLock { $0 }
    }

    func set(_ value: Value) {
        mutex.withLock { $0 = value }
    }

    func modify(_ body: (inout Value) -> Void) {
        mutex.withLock { body(&$0) }
    }
}

final class LiveMultiRouteHostFixture: Sendable {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let lanHost: HostQuicServer
    let lanPort: UInt16
    let tsHost: HostQuicServer?
    let tsPort: UInt16?
    let cfServer: HostDualWebSocketServer?
    let cfPort: UInt16?
    let remoteInputs = AtomicBox<[InputEvent]>([])
    let remoteSessions = AtomicBox<[UUID]>([])

    init(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        hostStore: PairedHostStore,
        identityStore: ClientIdentityStore,
        lanHost: HostQuicServer,
        lanPort: UInt16,
        tsHost: HostQuicServer? = nil,
        tsPort: UInt16? = nil,
        cfServer: HostDualWebSocketServer? = nil,
        cfPort: UInt16? = nil
    ) {
        self.hostKey = hostKey
        self.clientKey = clientKey
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.lanHost = lanHost
        self.lanPort = lanPort
        self.tsHost = tsHost
        self.tsPort = tsPort
        self.cfServer = cfServer
        self.cfPort = cfPort
    }

    func stop() async {
        await lanHost.stop()
        await tsHost?.stop()
        await cfServer?.stop()
    }
}

func makeLiveLANAndTailscaleFixture() async throws -> LiveMultiRouteHostFixture {
    let hostKey = NoisePrivateKey()
    let keychain = InMemoryClientKeychainBackend()
    let hostStore = PairedHostStore(backend: keychain)
    let identityStore = ClientIdentityStore(backend: keychain)
    let clientKey = try identityStore.loadOrCreateStaticKey().key
    let peerStore = InMemoryPeerStore()
    try await peerStore.savePeer(
        PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
    )
    let lanHost = HostQuicServer(
        hostStaticKey: hostKey,
        peerStore: peerStore,
        configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true)
    )
    let tsHost = HostQuicServer(
        hostStaticKey: hostKey,
        peerStore: peerStore,
        configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true)
    )
    let lanPort = try await lanHost.listen(port: 0)
    let tsPort = try await tsHost.listen(port: 0)
    let fixture = LiveMultiRouteHostFixture(
        hostKey: hostKey,
        clientKey: clientKey,
        hostStore: hostStore,
        identityStore: identityStore,
        lanHost: lanHost,
        lanPort: lanPort,
        tsHost: tsHost,
        tsPort: tsPort
    )
    await installQuicClickHandlers(on: lanHost, hostName: "Studio Mac", inputs: AtomicBox([]), sessions: AtomicBox([]))
    await installQuicClickHandlers(
        on: tsHost,
        hostName: "Studio Mac",
        inputs: fixture.remoteInputs,
        sessions: fixture.remoteSessions
    )
    return fixture
}

func makeLiveLANAndCloudflareFixture() async throws -> LiveMultiRouteHostFixture {
    let hostKey = NoisePrivateKey()
    let keychain = InMemoryClientKeychainBackend()
    let hostStore = PairedHostStore(backend: keychain)
    let identityStore = ClientIdentityStore(backend: keychain)
    let clientKey = try identityStore.loadOrCreateStaticKey().key
    let peerStore = InMemoryPeerStore()
    try await peerStore.savePeer(
        PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
    )
    let lanHost = HostQuicServer(
        hostStaticKey: hostKey,
        peerStore: peerStore,
        configuration: HostQuicConfiguration(hostName: "Studio Mac", defaultInputEnabled: true)
    )
    let cfServer = HostDualWebSocketServer(
        hostStaticKey: hostKey,
        peerStore: peerStore,
        routeMode: .namedTunnel(accessValidator: nil)
    )
    let lanPort = try await lanHost.listen(port: 0)
    let cfPort = try await cfServer.listen(port: 0)
    let fixture = LiveMultiRouteHostFixture(
        hostKey: hostKey,
        clientKey: clientKey,
        hostStore: hostStore,
        identityStore: identityStore,
        lanHost: lanHost,
        lanPort: lanPort,
        cfServer: cfServer,
        cfPort: cfPort
    )
    await installQuicClickHandlers(on: lanHost, hostName: "Studio Mac", inputs: AtomicBox([]), sessions: AtomicBox([]))
    let cfArbiter = await cfServer.arbiter
    await installArbiterClickHandlers(on: cfArbiter, hostName: "Studio Mac", inputs: fixture.remoteInputs)
    return fixture
}

func installQuicClickHandlers(
    on server: HostQuicServer,
    hostName: String,
    inputs: AtomicBox<[InputEvent]>,
    sessions: AtomicBox<[UUID]>
) async {
    await server.setSessionEventHandler { event in
        if case let .connected(session) = event {
            sessions.modify { $0.append(session.sessionID) }
        }
    }
    await server.setFrameHandler { sessionID, action, host in
        switch action {
        case .acceptControl(.hello):
            if let frame = try? makeFailoverWelcomeFrame(hostName: hostName) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
            if let surfaceFrames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display) {
                for surfaceFrame in surfaceFrames {
                    try? await host.sendFrame(surfaceFrame, forSession: sessionID)
                }
            }
        case let .acceptInput(surfaceInput):
            inputs.modify { $0.append(surfaceInput.event) }
        default:
            break
        }
    }
}

func installArbiterClickHandlers(
    on arbiter: HostSessionArbiter,
    hostName: String,
    inputs: AtomicBox<[InputEvent]>
) async {
    await arbiter.setFrameHandler { sessionID, action, host in
        switch action {
        case .acceptControl(.hello):
            if let frame = try? makeFailoverWelcomeFrame(hostName: hostName) {
                try? await host.sendFrame(frame, forSession: sessionID)
            }
            let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
            if let surfaceFrames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(display: display) {
                for surfaceFrame in surfaceFrames {
                    try? await host.sendFrame(surfaceFrame, forSession: sessionID)
                }
            }
        case let .acceptInput(surfaceInput):
            inputs.modify { $0.append(surfaceInput.event) }
        default:
            break
        }
    }
}

func makeFastFailoverConfig(
    maxCycles: Int = 3,
    baseBackoffSeconds: TimeInterval = 0.01,
    maxBackoffSeconds: TimeInterval = 0.05,
    staggerDelay: Duration = .milliseconds(5),
    sleeper: @escaping FailoverConfiguration.Sleeper = { try await Task.sleep(for: $0) }
) -> FailoverConfiguration {
    FailoverConfiguration(
        maxCycles: maxCycles,
        baseBackoffSeconds: baseBackoffSeconds,
        maxBackoffSeconds: maxBackoffSeconds,
        staggerDelay: staggerDelay,
        probeTimeoutSeconds: 1.0,
        connectTimeoutSeconds: 2.0,
        welcomeTimeoutSeconds: 2.0,
        sleeper: sleeper
    )
}
