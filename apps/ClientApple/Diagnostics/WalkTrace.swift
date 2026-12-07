import Foundation
import Observation
import QuartzCore

enum DisplayPresentationEvent: Equatable, Sendable {
    case presented(timestampNs: UInt64)
    case unmeasuredBatch(frameCount: Int, completedAtNs: UInt64)
}

struct PresentationMetricsTracker: Equatable, Sendable {
    private var lastDisplayedCount: Int?

    mutating func reset() {
        lastDisplayedCount = nil
    }

    mutating func syncBaseline(totalFrames: Int, droppedFrames: Int) {
        lastDisplayedCount = max(0, totalFrames - droppedFrames)
    }

    mutating func advance(totalFrames: Int, droppedFrames: Int) -> Int {
        let displayed = max(0, totalFrames - droppedFrames)
        guard let previous = lastDisplayedCount else {
            lastDisplayedCount = displayed
            return displayed
        }
        if displayed < previous {
            lastDisplayedCount = displayed
            return displayed
        }
        lastDisplayedCount = displayed
        return displayed - previous
    }
}

struct WalkTraceSummary: Equatable, Sendable, Codable {
    let frameCount: Int
    let unmeasuredFrameCount: Int
    let batchedPollCount: Int
    let inputCount: Int
    let unmeasuredInputCount: Int
    let p95FrameIntervalMs: Double?
    let p95InputToNextFrameMs: Double?
}

struct WalkTraceExport: Equatable, Sendable, Codable {
    static let clientInputToNextFrameScope =
        "client-input-to-next-frame-vsync-sampled; delayed or batched metrics polls are excluded from p95; " +
        "use 240 fps camera spot check for end-to-end latency"

    let version: Int
    let latencyScope: String
    let summary: WalkTraceSummary
    let framePresentTimesNs: [UInt64]
    let frameIntervalsNs: [UInt64]
    let inputTimesNs: [UInt64]
    let inputToNextFrameTimesNs: [UInt64]
}

@MainActor
@Observable
final class WalkTraceRecorder {
    typealias NowNanoseconds = @Sendable () -> UInt64

    nonisolated static func monotonicNanoseconds(fromMediaTime seconds: CFTimeInterval) -> UInt64 {
        guard seconds.isFinite, seconds > 0 else {
            return 0
        }
        return UInt64((seconds * 1_000_000_000.0).rounded())
    }

    private(set) var isEnabled: Bool
    private(set) var framePresentTimesNs: [UInt64] = []
    private(set) var frameIntervalsNs: [UInt64] = []
    private(set) var inputTimesNs: [UInt64] = []
    private(set) var inputToNextFrameTimesNs: [UInt64] = []
    private(set) var unmeasuredFrameCount = 0
    private(set) var batchedPollCount = 0
    private(set) var unmeasuredInputCount = 0

    @ObservationIgnored private let nowNanoseconds: NowNanoseconds
    @ObservationIgnored private var pendingInputTimesNs: [UInt64] = []
    @ObservationIgnored private var lastMeasuredFramePresentNs: UInt64?
    @ObservationIgnored var onEnabledChanged: ((Bool) -> Void)?

    init(
        isEnabled: Bool = false,
        nowNanoseconds: @escaping NowNanoseconds = {
            WalkTraceRecorder.monotonicNanoseconds(fromMediaTime: CACurrentMediaTime())
        }
    ) {
        self.isEnabled = isEnabled
        self.nowNanoseconds = nowNanoseconds
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            pendingInputTimesNs.removeAll()
            lastMeasuredFramePresentNs = nil
        }
        onEnabledChanged?(enabled)
    }

    func reset() {
        framePresentTimesNs.removeAll()
        frameIntervalsNs.removeAll()
        inputTimesNs.removeAll()
        inputToNextFrameTimesNs.removeAll()
        pendingInputTimesNs.removeAll()
        lastMeasuredFramePresentNs = nil
        unmeasuredFrameCount = 0
        batchedPollCount = 0
        unmeasuredInputCount = 0
    }

    func recordInputSent() {
        guard isEnabled else {
            return
        }
        let timestampNs = nowNanoseconds()
        inputTimesNs.append(timestampNs)
        pendingInputTimesNs.append(timestampNs)
    }

    func recordFramePresented(at timestampNs: UInt64? = nil) {
        guard isEnabled else {
            return
        }
        let presentNs = timestampNs ?? nowNanoseconds()
        if let previous = lastMeasuredFramePresentNs {
            let deltaNs = presentNs >= previous ? presentNs - previous : 0
            frameIntervalsNs.append(deltaNs)
        }
        lastMeasuredFramePresentNs = presentNs
        framePresentTimesNs.append(presentNs)
        guard !pendingInputTimesNs.isEmpty else {
            return
        }
        var remainingInputs: [UInt64] = []
        for inputNs in pendingInputTimesNs {
            if inputNs <= presentNs {
                inputToNextFrameTimesNs.append(presentNs - inputNs)
            } else {
                remainingInputs.append(inputNs)
            }
        }
        pendingInputTimesNs = remainingInputs
    }

    func recordUnmeasuredPresentationBatch(frameCount: Int, completedAtNs: UInt64) {
        guard isEnabled, frameCount > 0 else {
            return
        }
        unmeasuredFrameCount += frameCount
        batchedPollCount += 1
        lastMeasuredFramePresentNs = nil
        guard !pendingInputTimesNs.isEmpty else {
            return
        }
        var remainingInputs: [UInt64] = []
        for inputNs in pendingInputTimesNs {
            if inputNs <= completedAtNs {
                unmeasuredInputCount += 1
            } else {
                remainingInputs.append(inputNs)
            }
        }
        pendingInputTimesNs = remainingInputs
    }

    var summary: WalkTraceSummary {
        let frameIntervalsMs = frameIntervalsNs.map { Double($0) / 1_000_000.0 }
        let inputLatenciesMs = inputToNextFrameTimesNs.map { Double($0) / 1_000_000.0 }
        return WalkTraceSummary(
            frameCount: framePresentTimesNs.count,
            unmeasuredFrameCount: unmeasuredFrameCount,
            batchedPollCount: batchedPollCount,
            inputCount: inputToNextFrameTimesNs.count,
            unmeasuredInputCount: unmeasuredInputCount,
            p95FrameIntervalMs: Self.nearestRankPercentile(frameIntervalsMs, percentile: 0.95),
            p95InputToNextFrameMs: Self.nearestRankPercentile(inputLatenciesMs, percentile: 0.95)
        )
    }

    func makeExport() -> WalkTraceExport {
        WalkTraceExport(
            version: 1,
            latencyScope: WalkTraceExport.clientInputToNextFrameScope,
            summary: summary,
            framePresentTimesNs: framePresentTimesNs,
            frameIntervalsNs: frameIntervalsNs,
            inputTimesNs: inputTimesNs,
            inputToNextFrameTimesNs: inputToNextFrameTimesNs
        )
    }

    func exportJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(makeExport())
    }

    func exportJSONString() -> String {
        guard let data = try? exportJSONData(),
              let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }

    static func nearestRankPercentile(_ values: [Double], percentile: Double) -> Double? {
        guard !values.isEmpty else {
            return nil
        }
        let sorted = values.sorted()
        let rank = Int(ceil(percentile * Double(sorted.count)))
        let index = max(0, min(sorted.count - 1, rank - 1))
        return sorted[index]
    }
}
