import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import VetroHost

final class MutableTestClockBox: @unchecked Sendable {
    private let wallSeconds = Mutex<Int64>(1_800_000_000)
    private let uptime = Mutex(ContinuousClock.now)

    func now() -> Int64 { wallSeconds.withLock { $0 } }
    func monotonicNow() -> ContinuousClock.Instant { uptime.withLock { $0 } }
    func stepWallClock(by seconds: Int64) { wallSeconds.withLock { $0 += seconds } }
    func advance(by seconds: Int64) {
        stepWallClock(by: seconds)
        uptime.withLock { $0 += .seconds(seconds) }
    }
}

final class UnlockVerifyingHIDInjector: HIDEventInjector, @unchecked Sendable {
    private struct State {
        var actions: [InjectedHIDAction] = []
        var typedBuffer = ""
    }

    private let state = Mutex<State>(State())
    private let expectedPassword: String?
    private let onMatchedReturn: @Sendable () -> Void

    init(expectedPassword: String?, onMatchedReturn: @escaping @Sendable () -> Void) {
        self.expectedPassword = expectedPassword
        self.onMatchedReturn = onMatchedReturn
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        let shouldUnlock = state.withLock { current -> Bool in
            current.actions.append(action)
            switch action {
            case let .unicodeText(text):
                current.typedBuffer.append(text)
                return false
            case let .key(scancode, isDown, _) where scancode == HostUnlockPasswordTyper.returnKeyScancode && !isDown:
                let matched = expectedPassword != nil && current.typedBuffer == expectedPassword
                current.typedBuffer = ""
                return matched
            default:
                return false
            }
        }
        if shouldUnlock {
            onMatchedReturn()
        }
    }

    func count() -> Int { state.withLock { $0.actions.count } }
    func recordedActions() -> [InjectedHIDAction] { state.withLock { $0.actions } }
}

final class MutableAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private struct State {
        var isTrusted: Bool
        var chosenApps: Set<String>?
        var askedTargets: [ControlTarget] = []
        var requestCount = 0
    }

    let asksPerApp = true
    private let state: Mutex<State>
    init(trusted: Bool, chosenApps: Set<String>? = nil) {
        state = Mutex(State(isTrusted: trusted, chosenApps: chosenApps))
    }

    var askedTargets: [ControlTarget] { state.withLock { $0.askedTargets } }
    var requestCount: Int { state.withLock { $0.requestCount } }
    func setTrusted(_ value: Bool) { state.withLock { $0.isTrusted = value } }
    func setChosenApps(_ apps: Set<String>?) { state.withLock { $0.chosenApps = apps } }
    func isAccessibilityTrusted() -> Bool { state.withLock { $0.isTrusted } }
    func requestAccessibility() { state.withLock { $0.requestCount += 1 } }
    func canControl(_ target: ControlTarget) -> Bool {
        state.withLock { state in
            state.askedTargets.append(target)
            guard let chosenApps = state.chosenApps else { return state.isTrusted }
            return switch target {
            case .everyApp: false
            case let .app(bundleID): chosenApps.contains(bundleID)
            }
        }
    }
}

final class MutableScreenRecordingChecker: ScreenRecordingPermissionChecking {
    private let granted: Mutex<Bool>
    init(granted: Bool) { self.granted = Mutex(granted) }
    func setGranted(_ value: Bool) { granted.withLock { $0 = value } }
    func isScreenRecordingGranted() -> Bool { granted.withLock { $0 } }
    func requestScreenRecording() {}
}

private struct HarnessControllerDeps {
    let captureSource: CountingDisplayCaptureSource
    let injector: UnlockVerifyingHIDInjector
    let accessibilityChecker: MutableAccessibilityChecker
    let screenRecordingChecker: MutableScreenRecordingChecker
    let powerPort: UnlockTestPowerPort
    let auditLog: HostAuditLog
    let passwordStore: InMemoryHostUnlockPasswordStore
    let clockBox: MutableTestClockBox
    let productivityServices: HostProductivityServices
    let audioSource: (any SystemAudioSource)?
    let virtualDisplays: StubVirtualDisplayProvider
    let sleepObserver: any HostSystemSleepObserving
    let sleepNoticeLife: Duration
    let updateDriver: (any HostRemoteUpdateDriving)?
    let onlyThisDisplay: OnlyThisDisplayDriver?
    let blackScreens: HostBlackScreensServices?
}

private struct BiometricUnlockHarnessParts {
    let controller: HostSessionController
    let client: ClientQuicTransport
    let hostPublicKey: NoisePublicKey
    let clientKey: NoisePrivateKey
    let powerPort: UnlockTestPowerPort
    let injector: UnlockVerifyingHIDInjector
    let captureSource: CountingDisplayCaptureSource
    let accessibilityChecker: MutableAccessibilityChecker
    let screenRecordingChecker: MutableScreenRecordingChecker
    let passwordStore: InMemoryHostUnlockPasswordStore
    let auditLog: HostAuditLog
    let auditDir: URL
    let clockBox: MutableTestClockBox
    let virtualDisplays: StubVirtualDisplayProvider
}

@MainActor
final class BiometricUnlockTestHarness {
    let controller: HostSessionController
    let client: ClientQuicTransport
    let hostPublicKey: NoisePublicKey
    let clientKey: NoisePrivateKey
    let powerPort: UnlockTestPowerPort
    let injector: UnlockVerifyingHIDInjector
    let captureSource: CountingDisplayCaptureSource
    let accessibilityChecker: MutableAccessibilityChecker
    let screenRecordingChecker: MutableScreenRecordingChecker
    let passwordStore: InMemoryHostUnlockPasswordStore
    let auditLog: HostAuditLog
    let auditDir: URL
    let clockBox: MutableTestClockBox
    let virtualDisplays: StubVirtualDisplayProvider

    private var wirePayloads: [Data] = []
    private var pendingMessages: [ControlMessage] = []

    private init(_ parts: BiometricUnlockHarnessParts) {
        controller = parts.controller
        client = parts.client
        hostPublicKey = parts.hostPublicKey
        clientKey = parts.clientKey
        powerPort = parts.powerPort
        injector = parts.injector
        captureSource = parts.captureSource
        accessibilityChecker = parts.accessibilityChecker
        screenRecordingChecker = parts.screenRecordingChecker
        passwordStore = parts.passwordStore
        auditLog = parts.auditLog
        auditDir = parts.auditDir
        clockBox = parts.clockBox
        virtualDisplays = parts.virtualDisplays
    }

    static func start(
        initialScreenLocked: Bool,
        expectedPasswordToUnlock: String?,
        extraPeers: [PairedPeer] = [],
        displays: [DisplayDescriptor] = [
            DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        ],
        windows: [AdvertisedWindowEntry] = [],
        sendHello: Bool = true,
        productivityServices: HostProductivityServices = HostProductivityServices(),
        audioSource: (any SystemAudioSource)? = nil,
        sleepObserver: any HostSystemSleepObserving = InertSystemSleepObserver(),
        sleepNoticeLife: Duration = .seconds(30),
        updateDriver: (any HostRemoteUpdateDriving)? = nil,
        onlyThisDisplay: OnlyThisDisplayDriver? = nil,
        blackScreens: HostBlackScreensServices? = nil,
        chosenApps: Set<String>? = nil,
        waits: HostWaits = HostWaits()
    ) async throws -> BiometricUnlockTestHarness {
        let (hostKey, clientKey) = (NoisePrivateKey(), NoisePrivateKey())
        let (clockBox, powerPort) = (MutableTestClockBox(), UnlockTestPowerPort(initialLocked: initialScreenLocked))
        let injector = UnlockVerifyingHIDInjector(expectedPassword: expectedPasswordToUnlock) {
            powerPort.setScreenLocked(false)
        }
        let captureSource = CountingDisplayCaptureSource(displays: displays, windows: windows)
        let virtualDisplays = StubVirtualDisplayProvider(captureDouble: captureSource)
        let accessibilityChecker = MutableAccessibilityChecker(trusted: true, chosenApps: chosenApps)
        let screenRecordingChecker = MutableScreenRecordingChecker(granted: true)
        let passwordStore = InMemoryHostUnlockPasswordStore()
        let auditDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-unlock-audit-\(UUID().uuidString)", isDirectory: true)
        let auditLog = HostAuditLog(directoryURL: auditDir)
        let controller = try makeHarnessController(
            hostKey: hostKey,
            peers: [ownerPhone(key: clientKey)] + extraPeers,
            parts: HarnessControllerDeps(
                captureSource: captureSource,
                injector: injector,
                accessibilityChecker: accessibilityChecker,
                screenRecordingChecker: screenRecordingChecker,
                powerPort: powerPort,
                auditLog: auditLog,
                passwordStore: passwordStore,
                clockBox: clockBox,
                productivityServices: productivityServices,
                audioSource: audioSource,
                virtualDisplays: virtualDisplays,
                sleepObserver: sleepObserver,
                sleepNoticeLife: sleepNoticeLife,
                updateDriver: updateDriver,
                onlyThisDisplay: onlyThisDisplay,
                blackScreens: blackScreens
            )
        )
        controller.waits = waits
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let harness = BiometricUnlockTestHarness(BiometricUnlockHarnessParts(
            controller: controller,
            client: client,
            hostPublicKey: hostKey.publicKey,
            clientKey: clientKey,
            powerPort: powerPort,
            injector: injector,
            captureSource: captureSource,
            accessibilityChecker: accessibilityChecker,
            screenRecordingChecker: screenRecordingChecker,
            passwordStore: passwordStore,
            auditLog: auditLog,
            auditDir: auditDir,
            clockBox: clockBox,
            virtualDisplays: virtualDisplays
        ))
        if sendHello {
            try await harness.sendHello()
        }
        return harness
    }

    func sendHello() async throws {
        try await send(.hello(HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)))
    }

    func send(_ message: ControlMessage) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func requestSurface(_ message: (UUID) -> ControlMessage) async throws -> SurfaceOutcome {
        let request = UUID()
        try await send(message(request))
        return try await answer(to: request)
    }

    func answer(to request: UUID) async throws -> SurfaceOutcome {
        try await awaitMessage { message in
            guard case let .surfaceChanged(outcome) = message, outcome.requestID == request else { return nil }
            return outcome
        }
    }

    private static func ownerPhone(key: NoisePrivateKey) -> PairedPeer {
        PairedPeer(id: "peer-primary", name: "Owner iPhone", publicKey: key.publicKey, pairedAtUnixSeconds: 1000)
    }

    private static func makeDisplays(_ parts: HarnessControllerDeps) -> any VirtualDisplayProviding {
        guard let driver = parts.onlyThisDisplay else {
            return parts.virtualDisplays
        }
        return VetroDisplayManager(driver: driver, serialStore: InMemoryHostSerialStore())
    }

    private static func makeHarnessController(
        hostKey: NoisePrivateKey,
        peers: [PairedPeer],
        parts: HarnessControllerDeps
    ) throws -> HostSessionController {
        let clockBox = parts.clockBox
        let displayBounds = parts.captureSource.displayBounds
        return try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: peers),
            captureSource: parts.captureSource,
            audioSource: parts.audioSource,
            encoderFactory: instantEncoder,
            inputInjector: parts.injector,
            accessibilityChecker: parts.accessibilityChecker,
            screenRecordingChecker: parts.screenRecordingChecker,
            displayBoundsResolver: { _ in displayBounds.value },
            virtualDisplayManager: makeDisplays(parts),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            clock: { clockBox.now() },
            productivityServices: parts.productivityServices,
            powerServices: HostPowerServices(
                powerControlPort: parts.powerPort,
                sleepObserver: parts.sleepObserver,
                sleepNoticeLife: parts.sleepNoticeLife
            ),
            careServices: HostCareServices(auditLog: parts.auditLog),
            unlockServices: HostUnlockServices(
                passwordStore: parts.passwordStore,
                settings: .inMemory(),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                preReturnSettleDelay: .zero,
                unlockPollInterval: .zero,
                unlockPollAttempts: 3,
                monotonicNow: { clockBox.monotonicNow() }
            ),
            remoteUpdateDriver: parts.updateDriver,
            localProtocolFeatures: .v1Baseline,
            onlyThisDisplay: parts.onlyThisDisplay,
            blackScreens: parts.blackScreens
        )
    }

    func stop() async {
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: auditDir)
    }

    func capturedWirePayloads() -> [Data] { wirePayloads }

    func messagesOfALift() -> Int {
        wirePayloads.count { (try? ControlMessage.decode($0)) == .device(.letGo) }
    }

    func awaitLockState() async throws -> HostLockStatePayload {
        for _ in 0 ..< 12 {
            if case let .hostLockState(state) = try await nextControlMessage() { return state }
        }
        Issue.record("Timed out waiting for hostLockState")
        return HostLockStatePayload(
            isScreenLocked: false,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        )
    }

    func requestChallenge(requestID: UUID) async throws -> UnlockChallengePayload {
        let encoded = try ControlMessage.requestUnlockChallenge(requestID: requestID).encode()
        wirePayloads.append(encoded)
        try await client.sendFrame(WireFrame(channel: .control, payload: encoded))
        for _ in 0 ..< 12 {
            if case let .unlockChallenge(c) = try await nextControlMessage(), c.requestID == requestID { return c }
        }
        throw ProtocolError.truncatedFrame
    }

    func sendAndAwaitUnlockResult(_ outgoing: ControlMessage) async throws -> UnlockResultPayload {
        let encoded = try outgoing.encode()
        wirePayloads.append(encoded)
        try await client.sendFrame(WireFrame(channel: .control, payload: encoded))
        for _ in 0 ..< 12 {
            if case let .unlockResult(result) = try await nextControlMessage() { return result }
        }
        Issue.record("Timed out waiting for unlockResult")
        return UnlockResultPayload(requestID: UUID(), status: .failedUnlockDidNotClear)
    }

    func awaitNextSurfaceOutcome() async throws -> SurfaceOutcome {
        for _ in 0 ..< 16 {
            if case let .surfaceChanged(outcome) = try await nextControlMessage() { return outcome }
        }
        Issue.record("Timed out waiting for surfaceChanged")
        return SurfaceOutcome.unavailable(.captureFailed)
    }

    func awaitMessage<Value>(_ match: (ControlMessage) -> Value?) async throws -> Value {
        for _ in 0 ..< 16 {
            if let value = try await match(nextControlMessage()) { return value }
        }
        throw ProtocolError.truncatedFrame
    }

    func awaitPong(timestampMs: UInt64) async throws {
        for _ in 0 ..< 16 {
            if case let .pong(received) = try await nextControlMessage(), received == timestampMs { return }
        }
        Issue.record("Timed out waiting for pong \(timestampMs)")
    }

    func nextControlMessage() async throws -> ControlMessage {
        if !pendingMessages.isEmpty { return pendingMessages.removeFirst() }
        while true {
            let frame = try await client.receiveFrame()
            wirePayloads.append(frame.payload)
            if frame.channel == .control { return try ControlMessage.decode(frame.payload) }
        }
    }
}
