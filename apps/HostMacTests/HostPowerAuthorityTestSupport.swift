import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Synchronization
import TransportCore
@testable import NetworkAdapters
@testable import VetroHost

final class MainThreadTrapChecker: AccessibilityPermissionChecking {
    private struct State {
        var isTrusted = true
        var mainThreadChecks = 0
        var trap: (check: Int, action: @Sendable () async -> Void)?
    }

    private let state = Mutex(State())

    var mainThreadChecks: Int {
        state.withLock(\.mainThreadChecks)
    }

    func runDuringCheck(_ check: Int, _ action: @escaping @Sendable () async -> Void) {
        state.withLock { $0.trap = (check, action) }
    }

    func removePermission() {
        state.withLock { $0.isTrusted = false }
    }

    func isAccessibilityTrusted() -> Bool {
        guard Thread.isMainThread else {
            return state.withLock(\.isTrusted)
        }
        let action = state.withLock { current -> (@Sendable () async -> Void)? in
            current.mainThreadChecks += 1
            guard let trap = current.trap, trap.check == current.mainThreadChecks else {
                return nil
            }
            current.trap = nil
            return trap.action
        }
        if let action {
            let finished = DispatchSemaphore(value: 0)
            Task.detached {
                await action()
                finished.signal()
            }
            _ = finished.wait(timeout: .now() + 2)
        }
        return state.withLock(\.isTrusted)
    }
}

actor ObservedPeerStore: PeerStore {
    private let backing: InMemoryPeerStore
    private var readCount = 0
    private var onRead: (@Sendable (Int) async -> Void)?
    private var isReadable = true

    init(_ peers: [PairedPeer]) {
        backing = InMemoryPeerStore(initialPeers: peers)
    }

    func observeReads(_ onRead: (@Sendable (Int) async -> Void)?) {
        readCount = 0
        self.onRead = onRead
    }

    func failFromNowOn() {
        isReadable = false
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        guard isReadable else {
            throw .peerPersistenceFailed("read peers")
        }
        let peers = try await backing.loadPeers()
        readCount += 1
        await onRead?(readCount)
        return peers
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        try await backing.savePeer(peer)
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        try await backing.updateTailnetNodeID(nodeID, ofPeerWith: publicKey)
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        try await backing.clearTailnetNodeIDs()
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        guard isReadable else {
            throw .peerPersistenceFailed("remove a peer")
        }
        try await backing.revokePeer(publicKey: publicKey)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        try await backing.containsPeer(publicKey: publicKey)
    }
}

final class ManualPowerControlPort: HostPowerControlPort {
    private struct State {
        var calls: [PowerActionKind] = []
        var isLocked = false
        var onLock: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())
    private let locksAtOnce: Bool
    private let sleepSucceeds: Bool

    init(locksAtOnce: Bool = true, sleepSucceeds: Bool = true) {
        self.locksAtOnce = locksAtOnce
        self.sleepSucceeds = sleepSucceeds
    }

    var calls: [PowerActionKind] {
        state.withLock(\.calls)
    }

    var lockCalls: Int {
        calls.count { $0 == .lock }
    }

    var sleepCalls: Int {
        calls.count { $0 == .sleep }
    }

    func setLocked(_ isLocked: Bool) {
        state.withLock { $0.isLocked = isLocked }
    }

    func setOnLock(_ onLock: (@Sendable () -> Void)?) {
        state.withLock { $0.onLock = onLock }
    }

    func lockScreen() -> Bool {
        let onLock = state.withLock { current -> (@Sendable () -> Void)? in
            current.calls.append(.lock)
            if locksAtOnce {
                current.isLocked = true
            }
            return current.onLock
        }
        onLock?()
        return true
    }

    func isScreenLocked() -> Bool {
        state.withLock(\.isLocked)
    }

    func canSleepSystem() -> Bool {
        true
    }

    func sleepSystem() -> Bool {
        state.withLock { $0.calls.append(.sleep) }
        return sleepSucceeds
    }
}

@MainActor
struct HostPowerAuthorityHarness {
    let hostKey = NoisePrivateKey()
    let sessionPhoneKey = NoisePrivateKey()
    let quickPhoneKey = NoisePrivateKey()
    let secondQuickPhoneKey = NoisePrivateKey()
    let checker = MainThreadTrapChecker()
    let assertions = RecordingPowerAssertionPort()
    let port: ManualPowerControlPort
    let peers: ObservedPeerStore
    let controller: HostSessionController

    init(port: ManualPowerControlPort = ManualPowerControlPort(), lockPollAttempts: Int = 400) throws {
        self.port = port
        let keys = [sessionPhoneKey, quickPhoneKey, secondQuickPhoneKey]
        peers = ObservedPeerStore(keys.enumerated().map { index, key in
            PairedPeer(
                id: "phone-\(index)",
                name: "Phone \(index)",
                publicKey: key.publicKey,
                pairedAtUnixSeconds: 1000
            )
        })
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peers,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: checker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            powerServices: HostPowerServices(
                assertionPort: assertions,
                powerControlPort: port,
                lockPollInterval: .milliseconds(5),
                lockPollAttempts: lockPollAttempts
            )
        )
    }

    func openSession() async throws -> ClientQuicTransport {
        let client = ClientQuicTransport(clientStaticKey: sessionPhoneKey)
        guard let listeningPort = controller.listeningPort else {
            throw NetworkAdapterError.connectionClosed
        }
        _ = try await client.connect(host: "127.0.0.1", port: listeningPort, hostPublicKey: hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "iPad", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return client
    }

    func answerOfTheMac(to requestID: UUID, on client: ClientQuicTransport) async -> PowerActionStatus? {
        for _ in 0 ..< 20 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .seconds(10)) else {
                return nil
            }
            if frame.channel == .control,
               case let .powerActionResult(result)? = try? ControlMessage.decode(frame.payload),
               result.requestID == requestID {
                return result.status
            }
        }
        return nil
    }

    func stallControlWrites() async throws -> HostBoundedPauseGate {
        guard let arbiter = controller.sessionArbiter else {
            throw NetworkAdapterError.connectionClosed
        }
        let stalledWrite = HostBoundedPauseGate()
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            await stalledWrite.pauseOnce()
            try await proceed()
        }
        return stalledWrite
    }

    nonisolated func sendQuick(
        _ action: PowerActionKind,
        from key: NoisePrivateKey,
        to listeningPort: UInt16?
    ) async throws -> PowerActionStatus {
        guard let listeningPort else {
            throw NetworkAdapterError.connectionClosed
        }
        let requestID = UUID()
        let result = try await ClientQuicTransport(clientStaticKey: key).sendPowerAction(
            action,
            requestID: requestID,
            host: "127.0.0.1",
            port: listeningPort,
            hostPublicKey: hostKey.publicKey
        )
        guard result.requestID == requestID, result.action == action else {
            throw NetworkAdapterError.connectionClosed
        }
        return result.status
    }

    func countChecksBeforeTheLock(_ lock: () async throws -> Void) async throws -> Int {
        let checksBefore = checker.mainThreadChecks
        let checksAtLock = Mutex(0)
        port.setOnLock { [checker] in
            checksAtLock.withLock { $0 = checker.mainThreadChecks }
        }
        try await lock()
        port.setOnLock(nil)
        return checksAtLock.withLock { $0 } - checksBefore
    }
}
