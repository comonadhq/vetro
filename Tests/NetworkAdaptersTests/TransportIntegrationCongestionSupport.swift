import CapturePipeline
import CoreProtocol
import CoreVideo
import Foundation
import InputEngine
import RateControl
import Synchronization
@testable import NetworkAdapters

enum ClickLatencyFailureReason: Equatable, Sendable {
    case missingPong
    case missingHostInjection
    case latencyExceeded
}

enum ClickLatencyAcceptanceResult: Equatable, Sendable {
    case passed(p95Ms: Double)
    case failed(ClickLatencyFailureReason)
}

enum ClickLatencyAcceptanceEvaluator {
    static let maxAllowedP95Ms: Double = 80.0

    static func nearestRankP95(samplesMs: [Double]) -> Double? {
        guard !samplesMs.isEmpty else {
            return nil
        }
        let sorted = samplesMs.sorted()
        let rank = Int(ceil(0.95 * Double(sorted.count)))
        let index = min(sorted.count - 1, max(0, rank - 1))
        return sorted[index]
    }

    static func evaluate(
        expectedClicks: Int,
        ackedPongs: Int,
        injectedClickDownUpPairs: Int,
        latenciesMs: [Double]
    ) -> ClickLatencyAcceptanceResult {
        guard ackedPongs == expectedClicks, latenciesMs.count == expectedClicks else {
            return .failed(.missingPong)
        }
        guard injectedClickDownUpPairs == expectedClicks else {
            return .failed(.missingHostInjection)
        }
        guard let p95 = nearestRankP95(samplesMs: latenciesMs), p95 < maxAllowedP95Ms else {
            return .failed(.latencyExceeded)
        }
        return .passed(p95Ms: p95)
    }
}

final class CongestionRecordingInjector: HIDEventInjector, @unchecked Sendable {
    private struct RecordedClickEvent {
        let isDown: Bool
        let x: Double
        let y: Double
    }

    private struct State {
        var events: [RecordedClickEvent] = []
        var seenMouseDowns = 0
    }

    private let failOnMouseDownNumber: Int?
    private let state = Mutex(State())

    init(failOnMouseDownNumber: Int? = nil) {
        self.failOnMouseDownNumber = failOnMouseDownNumber
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        guard case let .mouseButton(click) = action, click.button == .left else {
            return
        }
        let isDown = click.isDown
        let x = click.x
        let y = click.y
        let shouldReject = state.withLock { current -> Bool in
            if isDown {
                current.seenMouseDowns += 1
                if let target = failOnMouseDownNumber, current.seenMouseDowns == target {
                    return true
                }
            }
            current.events.append(RecordedClickEvent(isDown: isDown, x: x, y: y))
            return false
        }
        if shouldReject {
            throw .eventCreationFailed("simulated host injection rejection")
        }
    }

    func hasExactInjectedPair(atX expectedX: Double, y expectedY: Double, tolerance: Double = 0.5) -> Bool {
        state.withLock { current in
            let matching = current.events.filter {
                abs($0.x - expectedX) <= tolerance && abs($0.y - expectedY) <= tolerance
            }
            return matching.count == 2 && matching[0].isDown && !matching[1].isDown
        }
    }

    var recordedEventCount: Int {
        state.withLock { $0.events.count }
    }
}

struct CongestionTrustedPermissionChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

struct CongestionUnlockedSecurityChecker: InputSessionSecurityChecking {
    func isScreenLocked() -> Bool {
        false
    }

    func isSecureEventInputEnabled() -> Bool {
        false
    }
}

actor CongestionStubCaptureSource: DisplayCaptureSource {
    private let display = DisplayDescriptor(id: 1, name: "Main", width: 640, height: 360, scaleFactor: 1)
    private var handlers: [UUID: @Sendable (CapturedPixelBuffer, UInt64) -> Void] = [:]

    func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
        [display]
    }

    func startCapture(
        streamID: UUID,
        displayID _: UInt32,
        configuration _: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
    ) async throws(CaptureError) {
        handlers[streamID] = onFrame
    }

    func stopCapture(streamID: UUID?) async {
        if let streamID {
            handlers.removeValue(forKey: streamID)
        } else {
            handlers.removeAll()
        }
    }

    func emit(_ buffer: CapturedPixelBuffer, timestampUs: UInt64) {
        for handler in handlers.values {
            handler(buffer, timestampUs)
        }
    }
}

actor CongestionEncoderProbe {
    private(set) var updatedBitrates: [Int] = []
    private(set) var emittedKeyframes = 0

    func recordRateUpdate(_ bitrateBps: Int) {
        updatedBitrates.append(bitrateBps)
    }

    func recordKeyframe() {
        emittedKeyframes += 1
    }
}

actor CongestionRecordingVideoEncoder: VideoFrameEncoder {
    private let inner: VideoToolboxEncoder
    private let probe: CongestionEncoderProbe

    init(configuration: VideoEncoderConfiguration, probe: CongestionEncoderProbe) throws(CaptureError) {
        inner = try VideoToolboxEncoder(configuration: configuration)
        self.probe = probe
    }

    func encodeFrame(
        pixelBuffer: CapturedPixelBuffer,
        presentationTimestampUs: UInt64,
        forceKeyframe: Bool
    ) async throws(CaptureError) -> VideoFramePacket {
        let packet = try await inner.encodeFrame(
            pixelBuffer: pixelBuffer,
            presentationTimestampUs: presentationTimestampUs,
            forceKeyframe: forceKeyframe
        )
        if packet.isKeyframe {
            await probe.recordKeyframe()
        }
        return packet
    }

    func updateRate(bitrateBps: Int, fps: Int) async throws(CaptureError) {
        try await inner.updateRate(bitrateBps: bitrateBps, fps: fps)
        await probe.recordRateUpdate(bitrateBps)
    }

    func requestNextKeyframe() async {
        await inner.requestNextKeyframe()
    }

    func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
        try await inner.allowFrameReorderingProperty()
    }

    func invalidate() async {
        await inner.invalidate()
    }
}

func makeCongestionPixelBuffer(width: Int = 640, height: Int = 360) throws -> CapturedPixelBuffer {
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
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        for row in 0 ..< height {
            let rowStart = row * bytesPerRow
            for col in 0 ..< width {
                let offset = rowStart + col * 4
                bytes[offset] = UInt8((col * 255) / max(1, width))
                bytes[offset + 1] = UInt8((row * 255) / max(1, height))
                bytes[offset + 2] = 0x90
                bytes[offset + 3] = 0xFF
            }
        }
    }
    return CapturedPixelBuffer(buffer)
}

func startSustainedVideoPump(source: CongestionStubCaptureSource) -> Task<Void, Never> {
    Task {
        guard let buffer = try? makeCongestionPixelBuffer() else {
            return
        }
        var timestampUs: UInt64 = 1000
        while !Task.isCancelled {
            await source.emit(buffer, timestampUs: timestampUs)
            timestampUs &+= 16000
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

func startLiveCongestionSampler(
    arbiter: HostSessionArbiter,
    coordinator: CaptureSessionCoordinator,
    sessionID: UUID
) -> Task<Void, Never> {
    Task {
        var previousDropped: UInt64 = 0
        var previousSent: UInt64 = 0
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .milliseconds(40))
            } catch {
                return
            }
            guard let sample = await arbiter.tunnelCongestion(forSession: sessionID) else {
                continue
            }
            let droppedDelta = sample.droppedMediaFrames >= previousDropped
                ? sample.droppedMediaFrames - previousDropped
                : sample.droppedMediaFrames
            let sentDelta = sample.sentMediaFrames >= previousSent
                ? sample.sentMediaFrames - previousSent
                : sample.sentMediaFrames
            previousDropped = sample.droppedMediaFrames
            previousSent = sample.sentMediaFrames
            let hasMedia = droppedDelta > 0 || sentDelta > 0
            let hasGap = sample.videoRecovery == .needsKeyframe
            guard sample.controlRTTMs != nil || hasMedia || sample.pendingMediaFrames > 0 || hasGap else {
                continue
            }
            let lossRatio: Double? = hasMedia
                ? CongestionSnapshot.windowDropRatio(droppedDelta: droppedDelta, sentDelta: sentDelta)
                : nil
            let snapshot = CongestionSnapshot(
                rttMs: sample.controlRTTMs,
                pendingMediaFrames: sample.pendingMediaFrames,
                packetLossRatio: lossRatio,
                hasUnrecoveredGap: hasGap
            )
            _ = await coordinator.reportCongestion(snapshot, ownerID: sessionID)
        }
    }
}

struct CongestionHarness {
    let arbiter: HostSessionArbiter
    let server: HostDualWebSocketServer
    let proxy: SeededPacketLossProxy
    let client: ClientDualWebSocketTransport
    let injector: CongestionRecordingInjector
    let captureSource: CongestionStubCaptureSource
    let encoderProbe: CongestionEncoderProbe
    let coordinator: CaptureSessionCoordinator
    let sessionID: UUID

    func stop() async {
        proxy.stop()
        await coordinator.stop(ownerID: sessionID)
        await client.close()
        await server.stop()
    }
}

struct ClickBenchmarkMeasurement {
    let measuredLatenciesMs: [Double]
    let correlatedMeasuredInjections: Int
}

struct LiveAdaptationSnapshot {
    let didReduceBitrate: Bool
    let emittedKeyframes: Int
    let observedControlRTT: Bool
    let videoSnapshot: CongestionVideoTracker.Snapshot
}

struct CongestionBenchmarkRun {
    let measurement: ClickBenchmarkMeasurement
    let samplerSnapshot: LiveAdaptationSnapshot
    let stats: ProxyImpairmentStats
}

func didBitrateDecrease(initial: Int, updates: [Int]) -> Bool {
    var previous = initial
    for bitrate in updates {
        if bitrate < previous {
            return true
        }
        previous = bitrate
    }
    return false
}
