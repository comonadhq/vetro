import CoreMedia
import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

actor ScriptedDisplayFocusTransport: ClientTransportSession {
    private(set) var sentFrames: [WireFrame] = []
    private(set) var sentControlMessages: [ControlMessage] = []
    private(set) var sentSurfaceInputs: [SurfaceInput] = []
    private(set) var closed = false

    private var answersPings = true
    private var windows = ScriptedWindows()
    private var inboundQueue: [WireFrame]
    private var failControlWritesRemaining = 0
    private var stallNextControlWrite = false
    private var stallNextBulkWrite = false
    private var stallNextWrite = false
    private var stalledMessage: (@Sendable (ControlMessage) -> Bool)?
    private var stalledWriteContinuation: CheckedContinuation<Void, any Error>?
    private var receiveContinuation: CheckedContinuation<WireFrame, any Error>?
    private var isDropped = false
    private var isGateClosed: Bool
    private var gate: CheckedContinuation<Void, Never>?

    init(initialInbound: [WireFrame] = [], waitsAtGate: Bool = false) {
        inboundQueue = initialInbound
        isGateClosed = waitsAtGate
    }

    var hasVisitorAtGate: Bool {
        gate != nil
    }

    var hasStalledWrite: Bool {
        stalledWriteContinuation != nil
    }

    func openGate() {
        isGateClosed = false
        gate?.resume()
        gate = nil
    }

    private func passGate() async {
        if isGateClosed {
            await withCheckedContinuation { gate = $0 }
        }
    }

    var displayRequests: [VirtualDisplayRequest?] {
        sentControlMessages.compactMap { message in
            guard case let .configureVirtualDisplay(_, request) = message else {
                return nil
            }
            return .some(request)
        }
    }

    func stopAnsweringPings() {
        answersPings = false
    }

    func answerWindows(
        moves: WindowArrangeOutcome? = .done,
        with answer: @escaping @Sendable (UInt64) -> WindowBoardAnswer?
    ) {
        (windows.answer, windows.moves) = (answer, moves)
        send(windows.answerOpenList())
    }

    private func send(_ message: WindowsMessage?) {
        if let message, let frame = try? WireFrame.control(.windows(message)) {
            enqueueInbound(frame)
        }
    }

    func setFailNextControlWrites(_ count: Int) {
        failControlWritesRemaining = count
    }

    func armStallNextControlWrite() {
        stallNextControlWrite = true
    }

    func armStall(of message: @escaping @Sendable (ControlMessage) -> Bool) {
        stalledMessage = message
    }

    private func stalls(_ frame: WireFrame) -> Bool {
        guard let stalledMessage, frame.channel == .control,
              let message = try? ControlMessage.decode(frame.payload), stalledMessage(message) else {
            return false
        }
        self.stalledMessage = nil
        return true
    }

    func armStallNextWrite() {
        stallNextWrite = true
    }

    func armStallNextBulkWrite() {
        stallNextBulkWrite = true
    }

    var isWriteStalled: Bool {
        stalledWriteContinuation != nil
    }

    func releaseStalledWrite() {
        stalledWriteContinuation?.resume()
        stalledWriteContinuation = nil
    }

    func enqueueInbound(_ frame: WireFrame) {
        if let continuation = receiveContinuation {
            receiveContinuation = nil
            continuation.resume(returning: frame)
        } else {
            inboundQueue.append(frame)
        }
    }

    func enqueueInbound(_ frames: [WireFrame]) {
        for frame in frames {
            enqueueInbound(frame)
        }
    }

    func simulateDrop() {
        isDropped = true
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        "123-456"
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        await passGate()
        return "123-456"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        await passGate()
        return "123-456"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        guard !closed else {
            throw .connectionClosed
        }
        if stallNextWrite || (frame.channel == .control && stallNextControlWrite)
            || (frame.channel == .bulk && stallNextBulkWrite) || stalls(frame) {
            stallNextWrite = false
            if frame.channel == .bulk {
                stallNextBulkWrite = false
            }
            if frame.channel == .control {
                stallNextControlWrite = false
            }
            do {
                try await withCheckedThrowingContinuation { continuation in
                    stalledWriteContinuation = continuation
                }
            } catch {
                throw .connectionClosed
            }
        }
        if frame.channel == .control, failControlWritesRemaining > 0 {
            failControlWritesRemaining -= 1
            throw .connectionFailed("simulated control write failure")
        }
        sentFrames.append(frame)
        if frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) {
            sentControlMessages.append(message)
            if answersPings, case let .ping(time) = message,
               let answer = try? WireFrame.control(.pong(timestampMs: time)) {
                enqueueInbound(answer)
            }
            if case let .windows(message) = message {
                send(windows.answer(to: message))
            }
        } else if frame.channel == .input, let surfaceInput = try? SurfaceInput.decode(frame.payload) {
            sentSurfaceInputs.append(surfaceInput)
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !inboundQueue.isEmpty {
            return inboundQueue.removeFirst()
        }
        guard !isDropped, !closed else {
            throw .connectionClosed
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                receiveContinuation = continuation
            }
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        closed = true
        openGate()
        stalledWriteContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        stalledWriteContinuation = nil
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }
}

@MainActor
final class DisplayFocusTestSink: VideoSampleDisplaySink {
    var layerStatus: DisplayLayerStatus = .rendering
    var isReadyForDisplay = true
    var autoReadyOnEnqueue = true
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    private(set) var enqueuedCount = 0
    private(set) var flushRemoveCount = 0

    func enqueue(_: ReadyVideoSample) {
        enqueuedCount += 1
        if autoReadyOnEnqueue {
            isReadyForDisplay = true
            onReadyForDisplayChanged?(true)
        }
    }

    func flushAndReset() {
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        flushRemoveCount += 1
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func markReadyForDisplay() {
        layerStatus = .rendering
        isReadyForDisplay = true
        onReadyForDisplayChanged?(true)
    }
}

struct DisplayFocusClientFixture {
    let store: WorkspaceStore
    let transport: ScriptedDisplayFocusTransport
    let sink: DisplayFocusTestSink
    let hostRecord: PairedHostRecord
    let primaryDisplay: DisplayDescriptor
    let secondaryDisplay: DisplayDescriptor
}

@MainActor
func makeDisplayFocusClientFixture(
    inputEnabled: Bool = true,
    surfaceRequestTimeout: Duration = .seconds(5),
    includeInitialSurfaceAndVideo: Bool = true,
    features: ProtocolFeatureSet = .v1Baseline,
    productivityConfig: ClientProductivityConfiguration = ClientProductivityConfiguration(),
    lock: FaceIDLockController? = nil,
    isPhone: Bool = true
) async throws -> DisplayFocusClientFixture {
    let primary = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)
    let secondary = DisplayDescriptor(id: 2, name: "Studio Display", width: 640, height: 360, scaleFactor: 2)
    let welcome = WelcomePayload(
        hostName: "Studio Mac",
        displays: [primary, secondary],
        inputEnabled: inputEnabled,
        features: features
    )
    var frames = try [WireFrame(channel: .control, payload: ControlMessage.welcome(welcome).encode())]
    if includeInitialSurfaceAndVideo {
        try frames.append(contentsOf: TestVideoEncoderHelper.makeInitialSurfaceFrames(
            display: primary,
            surfaceRevision: 1
        ))
    }

    let transport = ScriptedDisplayFocusTransport(initialInbound: frames)
    let sink = DisplayFocusTestSink()
    let hostKey = NoisePrivateKey()
    let record = PairedHostRecord(
        hostName: "Studio Mac",
        publicKeyHex: hostKey.publicKey.hexString,
        endpoints: [TransportRoute.localNetwork(host: "127.0.0.1", port: 9443).canonicalString],
        pairedAtUnixSeconds: 1_800_000_000,
        lastConnectedAtUnixSeconds: 1_800_000_000
    )
    let hostStore = PairedHostStore(backend: InMemoryClientKeychainBackend())
    try await hostStore.saveHost(record)
    let store = try WorkspaceStore(
        hostStore: hostStore,
        identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
        groupStore: DeviceGroupStore(backend: InMemoryClientKeychainBackend()),
        cloudflareAuthStore: CloudflareAuthStore(backend: InMemoryClientKeychainBackend()),
        entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
        videoRenderer: HardwareVideoRenderer(sink: sink),
        faceIDLockController: lock,
        macUnlockAuthenticator: MacUnlockBiometricAuthenticator(isPhoneIdiom: { isPhone }),
        enableBonjour: false,
        transportFactory: { _ in transport },
        connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw .connectionClosed },
        dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in throw .connectionClosed },
        tailnetSettings: makeIsolatedTailnetSettings(),
        networkPathMonitor: nil,
        surfaceRequestTimeout: surfaceRequestTimeout,
        productivityConfig: productivityConfig
    )
    store.privacy.cover = .strong
    await store.loadPairedHosts()
    try await store.connect(to: record)
    try await waitForClientCondition {
        store.connectionState.isConnected
            && (!includeInitialSurfaceAndVideo || store.readyInputSurfaceRevision == 1)
    }
    return DisplayFocusClientFixture(
        store: store,
        transport: transport,
        sink: sink,
        hostRecord: record,
        primaryDisplay: primary,
        secondaryDisplay: secondary
    )
}

@MainActor
func waitForClientCondition(
    timeout: Duration = .seconds(20),
    label: String = "ClientApple WorkspaceStore condition",
    condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("Timed out waiting for \(label)")
}

@MainActor
func waitUntilEarlierFramesHandled(on transport: ScriptedDisplayFocusTransport, pingTimestamp: UInt64) async throws {
    let ping = ControlMessage.ping(timestampMs: pingTimestamp)
    try await transport.enqueueInbound(WireFrame(channel: .control, payload: ping.encode()))
    try await waitForClientCondition {
        await transport.sentControlMessages.contains(.pong(timestampMs: pingTimestamp))
    }
}

func makeRawV1WelcomeFrame() throws -> WireFrame {
    var writer = BinaryWriter()
    writer.writeUInt8(1)
    writer.writeUInt16(1)
    try writer.writeString("Legacy Mac", maxBytes: 256)
    writer.writeUInt8(0)
    writer.writeBool(true)
    return try WireFrame(channel: .control, payload: writer.data)
}

func makeDisplayInfo(
    id: UInt32,
    isVirtual: Bool = false,
    aspect: DisplayAspect? = nil,
    width: UInt16,
    height: UInt16
) throws -> DisplaySurfaceInfo {
    try DisplaySurfaceInfo(
        displayID: id,
        isVirtual: isVirtual,
        aspect: aspect,
        width: width,
        height: height,
        scaleFactor: 2
    )
}

func enqueueSurfaceAndKeyframe(
    on transport: ScriptedDisplayFocusTransport,
    info: DisplaySurfaceInfo,
    revision: UInt64,
    requestID: UUID?
) async throws {
    try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
        info: info,
        surfaceRevision: revision,
        requestID: requestID
    ))
    try await transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
        surfaceRevision: revision,
        sequence: revision,
        isKeyframe: true
    ))
}
