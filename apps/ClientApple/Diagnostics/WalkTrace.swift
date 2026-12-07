import Foundation
import Observation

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
    let inputCount: Int
    let p95FrameIntervalMs: Double?
    let p95InputToNextFrameMs: Double?
}

struct WalkTraceExport: Equatable, Sendable, Codable {
    static let clientInputToNextFrameScope =
        "client-input-to-next-frame; use 240 fps camera spot check for end-to-end latency"

    let version: Int
    let latencyScope: String
    let summary: WalkTraceSummary
    let framePresentTimesNs: [UInt64]
    let inputTimesNs: [UInt64]
    let inputToNextFrameTimesNs: [UInt64]
}

@MainActor
@Observable
final class WalkTraceRecorder {
    typealias NowNanoseconds = @Sendable () -> UInt64

    private(set) var isEnabled: Bool
    private(set) var framePresentTimesNs: [UInt64] = []
    private(set) var inputTimesNs: [UInt64] = []
    private(set) var inputToNextFrameTimesNs: [UInt64] = []

    @ObservationIgnored private let nowNanoseconds: NowNanoseconds
    @ObservationIgnored private var pendingInputTimesNs: [UInt64] = []
    @ObservationIgnored var onEnabledChanged: ((Bool) -> Void)?

    init(
        isEnabled: Bool = false,
        nowNanoseconds: @escaping NowNanoseconds = { DispatchTime.now().uptimeNanoseconds }
    ) {
        self.isEnabled = isEnabled
        self.nowNanoseconds = nowNanoseconds
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            pendingInputTimesNs.removeAll()
        }
        onEnabledChanged?(enabled)
    }

    func reset() {
        framePresentTimesNs.removeAll()
        inputTimesNs.removeAll()
        inputToNextFrameTimesNs.removeAll()
        pendingInputTimesNs.removeAll()
    }

    func recordInputSent() {
        guard isEnabled else {
            return
        }
        let timestampNs = nowNanoseconds()
        inputTimesNs.append(timestampNs)
        pendingInputTimesNs.append(timestampNs)
    }

    func recordFramePresented() {
        guard isEnabled else {
            return
        }
        let presentNs = nowNanoseconds()
        framePresentTimesNs.append(presentNs)
        if !pendingInputTimesNs.isEmpty {
            for inputNs in pendingInputTimesNs {
                let latencyNs = presentNs >= inputNs ? presentNs - inputNs : 0
                inputToNextFrameTimesNs.append(latencyNs)
            }
            pendingInputTimesNs.removeAll(keepingCapacity: true)
        }
    }

    var summary: WalkTraceSummary {
        let frameIntervalsMs = computeFrameIntervalsMs()
        let inputLatenciesMs = inputToNextFrameTimesNs.map { Double($0) / 1_000_000.0 }
        return WalkTraceSummary(
            frameCount: framePresentTimesNs.count,
            inputCount: inputToNextFrameTimesNs.count,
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

    private func computeFrameIntervalsMs() -> [Double] {
        guard framePresentTimesNs.count >= 2 else {
            return []
        }
        var intervals: [Double] = []
        intervals.reserveCapacity(framePresentTimesNs.count - 1)
        for index in 1 ..< framePresentTimesNs.count {
            let previous = framePresentTimesNs[index - 1]
            let current = framePresentTimesNs[index]
            let deltaNs = current >= previous ? current - previous : 0
            intervals.append(Double(deltaNs) / 1_000_000.0)
        }
        return intervals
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
