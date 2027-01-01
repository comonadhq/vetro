import Foundation
import Testing
@testable import RateControl

@Suite("Host capture and encode pipeline latency telemetry")
struct PipelineLatencyTrackerTests {
    @Test("Empty tracker reports an empty snapshot and elapsedUs handles non-monotonic clocks")
    func emptyAndElapsedBoundaries() {
        let tracker = PipelineLatencyTracker()
        #expect(tracker.snapshot() == .empty)
        #expect(PipelineFrameTimings.elapsedUs(from: 5000, to: 2000) == 0)
        #expect(PipelineFrameTimings.elapsedUs(from: 2000, to: 2000) == 0)
        #expect(PipelineFrameTimings.elapsedUs(from: 1000, to: 4500) == 3)

        let saturated = PipelineFrameTimings(
            queueDelayUs: UInt64.max - 10,
            encodeDurationUs: 50,
            sendDurationUs: 50
        )
        #expect(saturated.totalPipelineUs == UInt64.max)
    }

    @Test("Percentiles match worked examples and ring buffer evicts oldest samples at capacity")
    func percentilesAndRingEviction() {
        var tracker = PipelineLatencyTracker(capacity: 4)
        let samples: [PipelineFrameTimings] = [
            PipelineFrameTimings(queueDelayUs: 1000, encodeDurationUs: 4000, sendDurationUs: 500),
            PipelineFrameTimings(queueDelayUs: 2000, encodeDurationUs: 6000, sendDurationUs: 1500),
            PipelineFrameTimings(queueDelayUs: 3000, encodeDurationUs: 8000, sendDurationUs: 2500),
            PipelineFrameTimings(queueDelayUs: 4000, encodeDurationUs: 10000, sendDurationUs: 3500)
        ]
        for sample in samples {
            tracker.record(sample)
        }
        let first = tracker.snapshot()
        #expect(first.totalRecordedFrames == 4)
        #expect(first.windowSampleCount == 4)
        #expect(first.queueDelay == StageLatencyStats(p50Ms: 2.0, p95Ms: 4.0, maxMs: 4.0))
        #expect(first.encodeDuration == StageLatencyStats(p50Ms: 6.0, p95Ms: 10.0, maxMs: 10.0))
        #expect(first.sendDuration == StageLatencyStats(p50Ms: 1.5, p95Ms: 3.5, maxMs: 3.5))
        #expect(first.totalPipeline == StageLatencyStats(p50Ms: 9.5, p95Ms: 17.5, maxMs: 17.5))

        tracker.record(PipelineFrameTimings(queueDelayUs: 10000, encodeDurationUs: 20000, sendDurationUs: 5000))
        let afterEvict = tracker.snapshot()
        #expect(afterEvict.totalRecordedFrames == 5)
        #expect(afterEvict.windowSampleCount == 4)
        #expect(afterEvict.queueDelay == StageLatencyStats(p50Ms: 3.0, p95Ms: 10.0, maxMs: 10.0))
        #expect(afterEvict.totalPipeline?.maxMs == 35.0)

        tracker.reset()
        #expect(tracker.snapshot() == .empty)
    }
}
