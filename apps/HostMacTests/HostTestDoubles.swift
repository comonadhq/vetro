import CapturePipeline
import CoreProtocol
import CoreVideo
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

struct HostTestFixture {
    let hostKey: NoisePrivateKey
    let captureSource: StubDisplayCaptureSource
    let injector: StubHIDInjector
    let controller: HostSessionController
}

@MainActor
func makeHostFixture(accessibilityTrusted: Bool) throws -> HostTestFixture {
    let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
    let captureSource = StubDisplayCaptureSource(displays: [display])
    let injector = StubHIDInjector()
    let accessChecker = StubAccessibilityChecker(trusted: accessibilityTrusted)
    let hostKey = NoisePrivateKey()
    let controller = try HostSessionController(
        hostStaticKey: hostKey,
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: InMemoryPeerStore(),
        captureSource: captureSource,
        inputInjector: injector,
        accessibilityChecker: accessChecker,
        screenRecordingChecker: StubScreenRecordingChecker(granted: true),
        displayBoundsResolver: { _ in .defaultBounds },
        tailnetSettings: makeIsolatedHostTailnetSettings()
    )
    return HostTestFixture(
        hostKey: hostKey,
        captureSource: captureSource,
        injector: injector,
        controller: controller
    )
}

actor StubDisplayCaptureSource: DisplayCaptureSource {
    private let displays: [DisplayDescriptor]
    private var streams: [UUID: @Sendable (CapturedPixelBuffer, UInt64) -> Void] = [:]
    private var stopGateArmed = false
    private var stopGateWaiter: CheckedContinuation<Void, Never>?
    private var startGateArmed = false
    private var startGateWaiter: CheckedContinuation<Void, Never>?
    private var startFailure: CaptureError?
    private(set) var isWaitingInStopCapture = false
    private(set) var isWaitingInStartCapture = false

    init(displays: [DisplayDescriptor], startFailure: CaptureError? = nil) {
        self.displays = displays
        self.startFailure = startFailure
    }

    func setStartFailure(_ error: CaptureError?) {
        startFailure = error
    }

    func armNextStartCaptureGate() {
        startGateArmed = true
    }

    func releaseStartCaptureGate() {
        startGateArmed = false
        isWaitingInStartCapture = false
        if let waiter = startGateWaiter {
            startGateWaiter = nil
            waiter.resume()
        }
    }

    func armNextStopCaptureGate() {
        stopGateArmed = true
    }

    func releaseStopCaptureGate() {
        stopGateArmed = false
        isWaitingInStopCapture = false
        if let waiter = stopGateWaiter {
            stopGateWaiter = nil
            waiter.resume()
        }
    }

    func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
        displays
    }

    func startCapture(
        streamID: UUID,
        displayID: UInt32,
        configuration _: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
    ) async throws(CaptureError) {
        if startGateArmed {
            startGateArmed = false
            isWaitingInStartCapture = true
            await withCheckedContinuation { continuation in
                startGateWaiter = continuation
            }
        }
        if let startFailure {
            throw startFailure
        }
        guard displays.contains(where: { $0.id == displayID }) else {
            throw .displayNotFound(displayID)
        }
        streams[streamID] = onFrame
    }

    func stopCapture(streamID: UUID?) async {
        if stopGateArmed {
            stopGateArmed = false
            isWaitingInStopCapture = true
            await withCheckedContinuation { continuation in
                stopGateWaiter = continuation
            }
        }
        if let streamID {
            streams.removeValue(forKey: streamID)
        } else {
            streams.removeAll()
        }
    }

    func emit(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
        for callback in streams.values {
            callback(buffer, timestampUs)
        }
    }
}

actor ScriptedKeyframeEncoder: VideoFrameEncoder {
    private var flags: [Bool]
    private var index = 0

    init(keyframeFlags: [Bool]) {
        flags = keyframeFlags
    }

    func encodeFrame(
        pixelBuffer _: CapturedPixelBuffer,
        presentationTimestampUs: UInt64,
        forceKeyframe _: Bool
    ) async throws(CaptureError) -> VideoFramePacket {
        let sequence = UInt64(index)
        let isKeyframe = index < flags.count ? flags[index] : false
        index += 1
        do {
            return try VideoFramePacket(
                sequence: sequence,
                timestampUs: presentationTimestampUs,
                codec: .hevc,
                isKeyframe: isKeyframe,
                width: 640,
                height: 360,
                payload: Data([0x00, 0x00, 0x00, 0x01, isKeyframe ? 0x26 : 0x02])
            )
        } catch {
            throw .streamFailed("\(error)")
        }
    }

    func updateRate(bitrateBps _: Int, fps _: Int) async throws(CaptureError) {}
    func requestNextKeyframe() async {}
    func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
        false
    }

    func invalidate() async {}
}

final class StubHIDInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        actions.withLock { $0.append(action) }
    }

    func count() -> Int {
        actions.withLock { $0.count }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }

    func hasMouseMoveAction() -> Bool {
        actions.withLock { recorded in
            recorded.contains { action in
                if case .mouseMove = action {
                    return true
                }
                return false
            }
        }
    }
}

final class GatedKeyReleaseInjector: HIDEventInjector, @unchecked Sendable {
    private let actions = Mutex<[InjectedHIDAction]>([])
    private let armed = Mutex<Bool>(false)
    private let enteredRelease = DispatchSemaphore(value: 0)
    private let continueRelease = DispatchSemaphore(value: 0)

    func armNextKeyUpGate() {
        armed.withLock { $0 = true }
    }

    func waitForKeyUpReleaseEntry(timeout: DispatchTime) -> Bool {
        enteredRelease.wait(timeout: timeout) == .success
    }

    func releaseGate() {
        continueRelease.signal()
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        let shouldBlock = armed.withLock { isArmed in
            guard isArmed, case .key(_, isDown: false, _) = action else {
                return false
            }
            isArmed = false
            return true
        }
        if shouldBlock {
            enteredRelease.signal()
            _ = continueRelease.wait(timeout: .now() + 2)
        }
        actions.withLock { $0.append(action) }
    }

    func recordedActions() -> [InjectedHIDAction] {
        actions.withLock { $0 }
    }

    func hasMouseMoveAction() -> Bool {
        actions.withLock { recorded in
            recorded.contains { action in
                if case .mouseMove = action {
                    return true
                }
                return false
            }
        }
    }
}

final class StubAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private struct State {
        var trusted: Bool
        var checks = 0
        var gateOnCheck: Int?
    }

    private let state: Mutex<State>
    private let enteredGate = DispatchSemaphore(value: 0)
    private let continueGate = DispatchSemaphore(value: 0)

    init(trusted: Bool) {
        state = Mutex(State(trusted: trusted))
    }

    func armGate(onCheckNumber checkNumber: Int) {
        state.withLock { $0.gateOnCheck = checkNumber }
    }

    func waitForGateEntry(timeout: DispatchTime) -> Bool {
        enteredGate.wait(timeout: timeout) == .success
    }

    func releaseGate() {
        continueGate.signal()
    }

    func isAccessibilityTrusted() -> Bool {
        let (trusted, shouldBlock) = state.withLock { current -> (Bool, Bool) in
            current.checks += 1
            let hitGate = current.gateOnCheck == current.checks
            if hitGate {
                current.gateOnCheck = nil
            }
            return (current.trusted, hitGate)
        }
        if shouldBlock {
            enteredGate.signal()
            _ = continueGate.wait(timeout: .now() + 2)
        }
        return trusted
    }

    func setTrusted(_ trusted: Bool) {
        state.withLock { $0.trusted = trusted }
    }

    func checkCount() -> Int {
        state.withLock { $0.checks }
    }
}

struct StubScreenRecordingChecker: ScreenRecordingPermissionChecking {
    let granted: Bool

    func isScreenRecordingGranted() -> Bool {
        granted
    }
}

final class StubIdentityKeychainBackend: KeychainRecordBackend, @unchecked Sendable {
    private let state = Mutex<(storage: [String: Data], failError: NetworkAdapterError?)>(([:], nil))

    func setFailError(_ error: NetworkAdapterError?) {
        state.withLock { $0.failError = error }
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        try state.withLock { current throws(NetworkAdapterError) in
            if let error = current.failError {
                throw error
            }
            return current.storage["\(service)::\(account)"]
        }
    }

    func writeData(
        _ data: Data,
        service: String,
        account: String,
        accessibleAfterFirstUnlock _: Bool
    ) throws(NetworkAdapterError) {
        try state.withLock { current throws(NetworkAdapterError) in
            if let error = current.failError {
                throw error
            }
            current.storage["\(service)::\(account)"] = data
        }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        try state.withLock { current throws(NetworkAdapterError) in
            if let error = current.failError {
                throw error
            }
            _ = current.storage.removeValue(forKey: "\(service)::\(account)")
        }
    }
}

@discardableResult
func sendHelloAndAwaitWelcome(
    on client: ClientQuicTransport,
    deviceName: String,
    supportsHEVC: Bool
) async throws -> Bool {
    try await sendHelloAndAwaitWelcomeWithSurface(
        on: client,
        deviceName: deviceName,
        supportsHEVC: supportsHEVC
    ).inputEnabled
}

func sendHelloAndAwaitWelcomeWithSurface(
    on client: ClientQuicTransport,
    deviceName: String,
    supportsHEVC: Bool
) async throws -> (inputEnabled: Bool, outcome: SurfaceOutcome?) {
    let payload = try ControlMessage.hello(
        HelloPayload(
            deviceName: deviceName,
            supportsHEVC: supportsHEVC,
            features: .v1Baseline.subtracting([.newAddresses, .askReadiness])
        )
    ).encode()
    try await client.sendFrame(WireFrame(channel: .control, payload: payload))
    let reply = try await client.receiveFrame()
    #expect(reply.channel == .control)
    let message = try ControlMessage.decode(reply.payload)
    guard case let .welcome(welcome) = message else {
        Issue.record("Expected welcome control reply after hello, got \(message)")
        return (false, nil)
    }
    let inputEnabled = welcome.inputEnabled
    let surfaceReply = try await client.receiveFrame()
    #expect(surfaceReply.channel == .control)
    let surfaceMessage = try ControlMessage.decode(surfaceReply.payload)
    guard case let .surfaceChanged(outcome) = surfaceMessage else {
        Issue.record("Expected initial surfaceChanged after welcome, got \(surfaceMessage)")
        return (inputEnabled, nil)
    }
    return (inputEnabled, outcome)
}

func awaitNextSurfaceRevision(on client: ClientQuicTransport) async throws -> UInt64 {
    let reply = try await client.receiveFrame()
    if case let .surfaceChanged(outcome) = try ControlMessage.decode(reply.payload) {
        return outcome.surfaceRevision
    }
    return 0
}

func makeTestPixelBuffer(width: Int, height: Int) throws -> CapturedPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_32BGRA,
        nil,
        &pixelBuffer
    )
    guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
        throw CaptureError.encodingFailed(status)
    }
    return CapturedPixelBuffer(buffer)
}

@MainActor
func waitUntilMain(
    timeout: Duration = .seconds(20),
    condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Timed out waiting for HostSessionController state")
}

@MainActor
func showFirstPicture(on controller: HostSessionController) async throws {
    try await waitUntilMain {
        controller.activeSessionWelcomeSent
            && controller.surfaceState.activeWelcomeGate?.shouldForwardPacket(isKeyframe: true) == true
    }
}

func receiveControlMessages(_ count: Int, on client: ClientQuicTransport) async throws -> [ControlMessage] {
    var messages: [ControlMessage] = []
    for _ in 0 ..< count {
        try await messages.append(ControlMessage.decode(client.receiveFrame().payload))
    }
    return messages
}

func receiveFrameWithTimeout(
    on client: ClientQuicTransport,
    timeout: Duration = .milliseconds(500)
) async -> WireFrame? {
    await withTaskGroup(of: WireFrame?.self) { group in
        group.addTask {
            try? await client.receiveFrame()
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let first = await group.next().flatMap(\.self)
        group.cancelAll()
        return first
    }
}
