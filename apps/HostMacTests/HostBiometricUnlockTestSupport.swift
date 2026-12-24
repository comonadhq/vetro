import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

final class MutableTestClockBox: @unchecked Sendable {
    private let current = Mutex<Int64>(1_800_000_000)
    func now() -> Int64 { current.withLock { $0 } }
    func advance(by seconds: Int64) { current.withLock { $0 += seconds } }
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

actor CountingDisplayCaptureSource: DisplayCaptureSource, WindowCaptureSource {
    private let heldStartGate = UnlockAsyncTestGate()
    private let heldListGate = UnlockAsyncTestGate()
    private var displays: [DisplayDescriptor]
    private var windows: [AdvertisedWindowEntry]
    private var starts = 0
    private var windowStarts = 0
    private var stopCalls = 0
    private var activeDisplayInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?
    private var activeWindowInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?
    private var shouldUserStopNextWindowStart = false
    private var blockedUserStopDisplayID: UInt32?
    private var windowStartThrowAfterRelease: CaptureError?
    private var displayStartGate = UnlockAsyncTestGate()
    private var windowStartGate = UnlockAsyncTestGate()
    private var stopGate = UnlockAsyncTestGate()

    init(displays: [DisplayDescriptor], windows: [AdvertisedWindowEntry] = []) {
        self.displays = displays
        self.windows = windows
    }

    func blockNextStopCapture() async { await stopGate.arm() }
    func awaitStopCaptureEntered() async { await stopGate.awaitEntered() }
    func releaseBlockedStopCapture() async { await stopGate.release() }
    func blockDisplayStartWithUserStop(displayID: UInt32) async {
        blockedUserStopDisplayID = displayID
        await displayStartGate.arm()
    }

    func awaitDisplayStartEntered() async { await displayStartGate.awaitEntered() }
    func releaseBlockedDisplayStart() async { await displayStartGate.release() }
    func startCallCount() -> Int { starts }

    func holdNextStart() async { await heldStartGate.arm() }
    func awaitHeldStart() async { await heldStartGate.awaitEntered() }
    func releaseHeldStart() async { await heldStartGate.release() }
    func holdNextList() async { await heldListGate.arm() }
    func awaitHeldList() async { await heldListGate.awaitEntered() }
    func releaseHeldList() async { await heldListGate.release() }
    func windowStartCallCount() -> Int { windowStarts }
    func stopCallCount() -> Int { stopCalls }
    func setDisplays(_ next: [DisplayDescriptor]) { displays = next }
    func setWindows(_ next: [AdvertisedWindowEntry]) { windows = next }
    func fireUserStopDuringNextWindowStart() { shouldUserStopNextWindowStart = true }
    func blockNextWindowStart(throwing error: CaptureError? = nil) async {
        windowStartThrowAfterRelease = error
        await windowStartGate.arm()
    }

    func awaitWindowStartEntered() async { await windowStartGate.awaitEntered() }
    func releaseBlockedWindowStart() async { await windowStartGate.release() }

    func simulateDisplayInactive(reason: DisplayStreamInactiveReason = .systemInactive) {
        let callback = activeDisplayInactive
        activeDisplayInactive = nil
        callback?(reason)
    }

    func simulateWindowInactive(reason: DisplayStreamInactiveReason = .systemInactive) {
        let callback = activeWindowInactive
        activeWindowInactive = nil
        callback?(reason)
    }

    func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
        await heldListGate.pauseIfArmed()
        return displays
    }

    func startCapture(
        streamID: UUID,
        displayID: UInt32,
        configuration: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
    ) async throws(CaptureError) {
        try await startCapture(
            streamID: streamID,
            displayID: displayID,
            configuration: configuration,
            onFrame: onFrame,
            onInactive: { _ in }
        )
    }

    func startCapture(
        streamID _: UUID,
        displayID: UInt32,
        configuration _: VideoEncoderConfiguration,
        onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
        onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
    ) async throws(CaptureError) {
        guard displays.contains(where: { $0.id == displayID }) else { throw .displayNotFound(displayID) }
        if blockedUserStopDisplayID == displayID {
            blockedUserStopDisplayID = nil
            await displayStartGate.pauseIfArmed()
            throw .userStopped
        }
        await heldStartGate.pauseIfArmed()
        activeDisplayInactive = onInactive
        starts += 1
    }

    func listWindows(catalogRevision: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
        windows.compactMap { entry in
            guard let id = try? WindowIdentity(
                      windowID: entry.descriptor.identity.windowID,
                      ownerPID: entry.descriptor.identity.ownerPID,
                      catalogRevision: catalogRevision
                  ),
                  let desc = try? WindowDescriptor(
                      identity: id,
                      title: entry.descriptor.title,
                      applicationName: entry.descriptor.applicationName,
                      bundleID: entry.descriptor.bundleID,
                      availability: entry.descriptor.availability
                  )
            else { return nil }
            return AdvertisedWindowEntry(
                descriptor: desc,
                windowFrameGlobalPoints: entry.windowFrameGlobalPoints,
                scaleFactor: entry.scaleFactor
            )
        }
    }

    func startWindowCapture(
        streamID: UUID,
        identity: WindowIdentity,
        configuration: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
        onInactive: @escaping @Sendable () -> Void
    ) async throws(CaptureError) {
        try await startWindowCapture(
            streamID: streamID,
            identity: identity,
            configuration: configuration,
            onFrame: onFrame,
            onInactiveWithReason: { _ in onInactive() }
        )
    }

    func startWindowCapture(
        streamID _: UUID,
        identity: WindowIdentity,
        configuration _: VideoEncoderConfiguration,
        onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
        onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
    ) async throws(CaptureError) {
        guard windows.contains(where: {
            $0.descriptor.identity.windowID == identity.windowID
                && $0.descriptor.identity.ownerPID == identity.ownerPID
        }) else {
            throw .windowNotFound(identity.windowID)
        }
        activeWindowInactive = onInactiveWithReason
        windowStarts += 1
        if shouldUserStopNextWindowStart {
            shouldUserStopNextWindowStart = false
            onInactiveWithReason(.userStopped)
            try? await Task.sleep(for: .milliseconds(15))
        }
        await windowStartGate.pauseIfArmed()
        if let thrown = windowStartThrowAfterRelease {
            windowStartThrowAfterRelease = nil
            throw thrown
        }
    }

    func stopCapture(streamID _: UUID?) async {
        stopCalls += 1
        await stopGate.pauseIfArmed()
    }
}

private actor UnlockAsyncTestGate {
    private var armed = false
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func arm() { (armed, entered) = (true, false) }
    func awaitEntered() async { if !entered { await withCheckedContinuation { enteredContinuation = $0 } } }

    func pauseIfArmed() async {
        guard armed else { return }
        armed = false
        entered = true
        let wait = enteredContinuation
        enteredContinuation = nil
        wait?.resume()
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func release() {
        let wait = releaseContinuation
        releaseContinuation = nil
        wait?.resume()
    }
}

final class MutableAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private let trusted: Mutex<Bool>
    init(trusted: Bool) { self.trusted = Mutex(trusted) }
    func setTrusted(_ value: Bool) { trusted.withLock { $0 = value } }
    func isAccessibilityTrusted() -> Bool { trusted.withLock { $0 } }
}

private struct HarnessControllerDeps {
    let captureSource: CountingDisplayCaptureSource
    let injector: UnlockVerifyingHIDInjector
    let accessibilityChecker: MutableAccessibilityChecker
    let powerPort: UnlockTestPowerPort
    let auditLog: HostAuditLog
    let passwordStore: InMemoryHostUnlockPasswordStore
    let clockBox: MutableTestClockBox
    let productivityServices: HostProductivityServices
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
    let passwordStore: InMemoryHostUnlockPasswordStore
    let auditLog: HostAuditLog
    let auditDir: URL
    let clockBox: MutableTestClockBox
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
    let passwordStore: InMemoryHostUnlockPasswordStore
    let auditLog: HostAuditLog
    let auditDir: URL
    let clockBox: MutableTestClockBox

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
        passwordStore = parts.passwordStore
        auditLog = parts.auditLog
        auditDir = parts.auditDir
        clockBox = parts.clockBox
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
        productivityServices: HostProductivityServices = HostProductivityServices()
    ) async throws -> BiometricUnlockTestHarness {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let clockBox = MutableTestClockBox()
        let powerPort = UnlockTestPowerPort(initialLocked: initialScreenLocked)
        let injector = UnlockVerifyingHIDInjector(expectedPassword: expectedPasswordToUnlock) {
            powerPort.setScreenLocked(false)
        }
        let captureSource = CountingDisplayCaptureSource(displays: displays, windows: windows)
        let accessibilityChecker = MutableAccessibilityChecker(trusted: true)
        let passwordStore = InMemoryHostUnlockPasswordStore()
        let auditDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-unlock-audit-\(UUID().uuidString)", isDirectory: true)
        let auditLog = HostAuditLog(directoryURL: auditDir)
        let primaryPeer = PairedPeer(
            id: "peer-primary",
            name: "Owner iPhone",
            publicKey: clientKey.publicKey,
            pairedAtUnixSeconds: 1000
        )
        let controller = try makeHarnessController(
            hostKey: hostKey,
            peers: [primaryPeer] + extraPeers,
            parts: HarnessControllerDeps(
                captureSource: captureSource,
                injector: injector,
                accessibilityChecker: accessibilityChecker,
                powerPort: powerPort,
                auditLog: auditLog,
                passwordStore: passwordStore,
                clockBox: clockBox,
                productivityServices: productivityServices
            )
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        if sendHello {
            let helloBytes = try ControlMessage.hello(
                HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: .v1Baseline)
            ).encode()
            try await client.sendFrame(WireFrame(channel: .control, payload: helloBytes))
        }
        return BiometricUnlockTestHarness(BiometricUnlockHarnessParts(
            controller: controller,
            client: client,
            hostPublicKey: hostKey.publicKey,
            clientKey: clientKey,
            powerPort: powerPort,
            injector: injector,
            captureSource: captureSource,
            accessibilityChecker: accessibilityChecker,
            passwordStore: passwordStore,
            auditLog: auditLog,
            auditDir: auditDir,
            clockBox: clockBox
        ))
    }

    private static func makeHarnessController(
        hostKey: NoisePrivateKey,
        peers: [PairedPeer],
        parts: HarnessControllerDeps
    ) throws -> HostSessionController {
        let clockBox = parts.clockBox
        return try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: peers),
            captureSource: parts.captureSource,
            inputInjector: parts.injector,
            accessibilityChecker: parts.accessibilityChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            clock: { clockBox.now() },
            productivityServices: parts.productivityServices,
            powerServices: HostPowerServices(powerControlPort: parts.powerPort),
            careServices: HostCareServices(auditLog: parts.auditLog),
            unlockServices: HostUnlockServices(
                passwordStore: parts.passwordStore,
                settings: .inMemory(),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                preReturnSettleDelay: .zero,
                unlockPollInterval: .zero,
                unlockPollAttempts: 3
            ),
            localProtocolFeatures: .v1Baseline
        )
    }

    func stop() async {
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: auditDir)
    }

    func capturedWirePayloads() -> [Data] { wirePayloads }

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

    private func nextControlMessage() async throws -> ControlMessage {
        if !pendingMessages.isEmpty { return pendingMessages.removeFirst() }
        while true {
            let frame = try await client.receiveFrame()
            wirePayloads.append(frame.payload)
            if frame.channel == .control { return try ControlMessage.decode(frame.payload) }
        }
    }
}
