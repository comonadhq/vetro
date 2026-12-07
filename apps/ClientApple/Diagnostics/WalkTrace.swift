import CoreTransferable
import Foundation
import Observation
import QuartzCore
import UniformTypeIdentifiers

enum DisplayPresentationEvent: Equatable, Sendable {
    case presented(timestampNs: UInt64)
    case unmeasuredBatch(frameCount: Int, completedAtNs: UInt64)
}

struct WalkTraceExportDocument: Transferable {
    let exportData: @MainActor @Sendable () throws -> Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { document in
            try await document.exportData()
        }
    }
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
    static let empty = WalkTraceSummary(
        frameCount: 0,
        unmeasuredFrameCount: 0,
        batchedPollCount: 0,
        inputCount: 0,
        unmeasuredInputCount: 0,
        p95FrameIntervalMs: nil,
        p95InputToNextFrameMs: nil
    )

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

    static let defaultLiveSummaryRefreshIntervalNs: UInt64 = 250_000_000

    nonisolated static func monotonicNanoseconds(fromMediaTime seconds: CFTimeInterval) -> UInt64 {
        guard seconds.isFinite, seconds > 0 else {
            return 0
        }
        return UInt64((seconds * 1_000_000_000.0).rounded())
    }

    private(set) var isEnabled: Bool
    private(set) var liveSummary: WalkTraceSummary = .empty
    private(set) var hasRecordedSamples = false

    @ObservationIgnored private(set) var framePresentTimesNs: [UInt64] = []
    @ObservationIgnored private(set) var frameIntervalsNs: [UInt64] = []
    @ObservationIgnored private(set) var inputTimesNs: [UInt64] = []
    @ObservationIgnored private(set) var inputToNextFrameTimesNs: [UInt64] = []
    @ObservationIgnored private(set) var unmeasuredFrameCount = 0
    @ObservationIgnored private(set) var batchedPollCount = 0
    @ObservationIgnored private(set) var unmeasuredInputCount = 0

    @ObservationIgnored private let nowNanoseconds: NowNanoseconds
    @ObservationIgnored private let liveSummaryRefreshIntervalNs: UInt64
    @ObservationIgnored private var pendingInputTimesNs: [UInt64] = []
    @ObservationIgnored private var lastMeasuredFramePresentNs: UInt64?
    @ObservationIgnored private var cachedSummary: WalkTraceSummary? = .empty
    @ObservationIgnored private var lastLiveSummaryRefreshNs: UInt64?
    @ObservationIgnored var onEnabledChanged: ((Bool) -> Void)?

    init(
        isEnabled: Bool = false,
        liveSummaryRefreshIntervalNs: UInt64 = WalkTraceRecorder.defaultLiveSummaryRefreshIntervalNs,
        nowNanoseconds: @escaping NowNanoseconds = {
            WalkTraceRecorder.monotonicNanoseconds(fromMediaTime: CACurrentMediaTime())
        }
    ) {
        self.isEnabled = isEnabled
        self.liveSummaryRefreshIntervalNs = liveSummaryRefreshIntervalNs
        self.nowNanoseconds = nowNanoseconds
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            pendingInputTimesNs.removeAll()
            lastMeasuredFramePresentNs = nil
            publishLiveSummary(at: nowNanoseconds())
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
        cachedSummary = .empty
        lastLiveSummaryRefreshNs = nil
        hasRecordedSamples = false
        liveSummary = .empty
    }

    func recordInputSent() {
        guard isEnabled else {
            return
        }
        let timestampNs = nowNanoseconds()
        inputTimesNs.append(timestampNs)
        pendingInputTimesNs.append(timestampNs)
        markMutated(at: timestampNs)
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
        if !pendingInputTimesNs.isEmpty {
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
        markMutated(at: max(nowNanoseconds(), presentNs))
    }

    func recordUnmeasuredPresentationBatch(frameCount: Int, completedAtNs: UInt64) {
        guard isEnabled, frameCount > 0 else {
            return
        }
        unmeasuredFrameCount += frameCount
        batchedPollCount += 1
        lastMeasuredFramePresentNs = nil
        if !pendingInputTimesNs.isEmpty {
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
        markMutated(at: max(nowNanoseconds(), completedAtNs))
    }

    var summary: WalkTraceSummary {
        if let cachedSummary {
            return cachedSummary
        }
        let frameIntervalsMs = frameIntervalsNs.map { Double($0) / 1_000_000.0 }
        let inputLatenciesMs = inputToNextFrameTimesNs.map { Double($0) / 1_000_000.0 }
        let computed = WalkTraceSummary(
            frameCount: framePresentTimesNs.count,
            unmeasuredFrameCount: unmeasuredFrameCount,
            batchedPollCount: batchedPollCount,
            inputCount: inputToNextFrameTimesNs.count,
            unmeasuredInputCount: unmeasuredInputCount,
            p95FrameIntervalMs: Self.nearestRankPercentile(frameIntervalsMs, percentile: 0.95),
            p95InputToNextFrameMs: Self.nearestRankPercentile(inputLatenciesMs, percentile: 0.95)
        )
        cachedSummary = computed
        return computed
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

    private func markMutated(at timestampNs: UInt64) {
        cachedSummary = nil
        let isFirstSample = !hasRecordedSamples
        if isFirstSample {
            hasRecordedSamples = true
        }
        if isFirstSample || shouldRefreshLiveSummary(at: timestampNs) {
            publishLiveSummary(at: timestampNs)
        }
    }

    private func shouldRefreshLiveSummary(at timestampNs: UInt64) -> Bool {
        guard let lastRefresh = lastLiveSummaryRefreshNs else {
            return true
        }
        return timestampNs >= lastRefresh && timestampNs - lastRefresh >= liveSummaryRefreshIntervalNs
    }

    private func publishLiveSummary(at timestampNs: UInt64) {
        let current = summary
        lastLiveSummaryRefreshNs = timestampNs
        if liveSummary != current {
            liveSummary = current
        }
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
