import CapturePipeline
import CoreProtocol
import CoreVideo
import Foundation
import InputEngine
import Synchronization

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
    private let actions = Mutex<[InjectedHIDAction]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        actions.withLock { $0.append(action) }
    }

    func mouseDownUpPairCount() -> Int {
        actions.withLock { recorded in
            var downs = 0
            var ups = 0
            for action in recorded {
                if case .mouseButton(button: .left, isDown: true, x: _, y: _) = action {
                    downs += 1
                } else if case .mouseButton(button: .left, isDown: false, x: _, y: _) = action {
                    ups += 1
                }
            }
            return min(downs, ups)
        }
    }
}

struct CongestionTrustedPermissionChecker: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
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

actor CongestionScriptedEncoder: VideoFrameEncoder {
    private var sequence: UInt64 = 0
    private var nextKeyframeForced = false
    private(set) var updatedBitrates: [Int] = []
    private(set) var emittedKeyframes = 0

    func encodeFrame(
        pixelBuffer _: CapturedPixelBuffer,
        presentationTimestampUs: UInt64,
        forceKeyframe: Bool
    ) async throws(CaptureError) -> VideoFramePacket {
        let isKeyframe = sequence == 0 || forceKeyframe || nextKeyframeForced
        nextKeyframeForced = false
        let currentSeq = sequence
        sequence &+= 1
        if isKeyframe {
            emittedKeyframes += 1
        }
        var payload = Data([0x00, 0x00, 0x00, 0x01, isKeyframe ? 0x26 : 0x02])
        payload.append(Data(repeating: isKeyframe ? 0x5A : 0x2B, count: isKeyframe ? 4096 : 2048))
        do {
            return try VideoFramePacket(
                sequence: currentSeq,
                timestampUs: presentationTimestampUs,
                codec: .hevc,
                isKeyframe: isKeyframe,
                width: 640,
                height: 360,
                payload: payload
            )
        } catch {
            throw .streamFailed("\(error)")
        }
    }

    func updateRate(bitrateBps: Int, fps _: Int) async throws(CaptureError) {
        updatedBitrates.append(bitrateBps)
    }

    func requestNextKeyframe() async {
        nextKeyframeForced = true
    }

    func allowFrameReorderingProperty() async throws(CaptureError) -> Bool {
        false
    }

    func invalidate() async {}
}
