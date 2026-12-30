import Foundation

public struct PipelineFrameTimings: Equatable, Sendable {
    public let queueDelayUs: UInt64
    public let encodeDurationUs: UInt64
    public let sendDurationUs: UInt64

    public var totalPipelineUs: UInt64 {
        let queuePlusEncode = Self.saturatingAdd(queueDelayUs, encodeDurationUs)
        return Self.saturatingAdd(queuePlusEncode, sendDurationUs)
    }

    public init(queueDelayUs: UInt64, encodeDurationUs: UInt64, sendDurationUs: UInt64) {
        self.queueDelayUs = queueDelayUs
        self.encodeDurationUs = encodeDurationUs
        self.sendDurationUs = sendDurationUs
    }

    public static func elapsedUs(from startNs: UInt64, to endNs: UInt64) -> UInt64 {
        guard endNs > startNs else { return 0 }
        return (endNs - startNs) / 1000
    }

    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : sum
    }
}

public struct StageLatencyStats: Equatable, Sendable, Codable {
    public let p50Ms: Double
    public let p95Ms: Double
    public let maxMs: Double

    public init(p50Ms: Double, p95Ms: Double, maxMs: Double) {
        self.p50Ms = p50Ms
        self.p95Ms = p95Ms
        self.maxMs = maxMs
    }
}

public struct PipelineLatencySnapshot: Equatable, Sendable, Codable {
    public static let empty = Self(
        totalRecordedFrames: 0,
        windowSampleCount: 0,
        queueDelay: nil,
        encodeDuration: nil,
        sendDuration: nil,
        totalPipeline: nil
    )

    public let totalRecordedFrames: UInt64
    public let windowSampleCount: Int
    public let queueDelay: StageLatencyStats?
    public let encodeDuration: StageLatencyStats?
    public let sendDuration: StageLatencyStats?
    public let totalPipeline: StageLatencyStats?

    public init(
        totalRecordedFrames: UInt64,
        windowSampleCount: Int,
        queueDelay: StageLatencyStats?,
        encodeDuration: StageLatencyStats?,
        sendDuration: StageLatencyStats?,
        totalPipeline: StageLatencyStats?
    ) {
        self.totalRecordedFrames = totalRecordedFrames
        self.windowSampleCount = windowSampleCount
        self.queueDelay = queueDelay
        self.encodeDuration = encodeDuration
        self.sendDuration = sendDuration
        self.totalPipeline = totalPipeline
    }
}

public struct PipelineLatencyTracker: Equatable, Sendable {
    public static let defaultCapacity = 128

    public let capacity: Int
    private var samples: [PipelineFrameTimings] = []
    private var nextWriteIndex = 0
    public private(set) var totalRecordedFrames: UInt64 = 0

    public init(capacity: Int = defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public mutating func record(_ timings: PipelineFrameTimings) {
        totalRecordedFrames &+= 1
        if samples.count < capacity {
            samples.append(timings)
        } else {
            samples[nextWriteIndex] = timings
        }
        nextWriteIndex = (nextWriteIndex + 1) % capacity
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        nextWriteIndex = 0
        totalRecordedFrames = 0
    }

    public func snapshot() -> PipelineLatencySnapshot {
        guard !samples.isEmpty else { return .empty }
        return PipelineLatencySnapshot(
            totalRecordedFrames: totalRecordedFrames,
            windowSampleCount: samples.count,
            queueDelay: Self.stats(from: samples.map(\.queueDelayUs)),
            encodeDuration: Self.stats(from: samples.map(\.encodeDurationUs)),
            sendDuration: Self.stats(from: samples.map(\.sendDurationUs)),
            totalPipeline: Self.stats(from: samples.map(\.totalPipelineUs))
        )
    }

    private static func stats(from valuesUs: [UInt64]) -> StageLatencyStats? {
        guard !valuesUs.isEmpty else { return nil }
        let sorted = valuesUs.sorted()
        return StageLatencyStats(
            p50Ms: Double(nearestRank(in: sorted, percentile: 0.50)) / 1000.0,
            p95Ms: Double(nearestRank(in: sorted, percentile: 0.95)) / 1000.0,
            maxMs: Double(sorted[sorted.count - 1]) / 1000.0
        )
    }

    private static func nearestRank(in sorted: [UInt64], percentile: Double) -> UInt64 {
        let rank = Int(ceil(Double(sorted.count) * percentile))
        let index = min(max(rank - 1, 0), sorted.count - 1)
        return sorted[index]
    }
}
