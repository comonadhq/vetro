import Foundation
import Observation
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import VetroClient

extension WalkTraceTests {
    @Test("DisplayPresentationObserver uses refresh timestamps and quarantines delayed batched metrics")
    func displayPresentationObserverUsesRefreshTimestampsAndQuarantinesDelayedBatches() throws {
        let clock = ManualTraceClock(startNs: 0)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        var pendingCompletion: (@MainActor @Sendable (VideoPerformanceMetricsSnapshot?) -> Void)?
        let observer = makeObserver(clock: clock, trace: trace) { pendingCompletion = $0 }

        observer.setEnabled(true)
        complete(&pendingCompletion, total: 0, dropped: 0)

        deliverRefresh(observer, clock: clock, at: 16_000_000)
        clock.set(18_000_000)
        trace.recordInputSent()
        clock.set(19_000_000)
        complete(&pendingCompletion, total: 1, dropped: 0)
        #expect(trace.framePresentTimesNs == [16_000_000])
        #expect(trace.inputToNextFrameTimesNs.isEmpty)

        deliverRefresh(observer, clock: clock, at: 32_000_000)
        clock.set(33_000_000)
        complete(&pendingCompletion, total: 2, dropped: 0)
        #expect(trace.framePresentTimesNs == [16_000_000, 32_000_000])
        #expect(trace.inputToNextFrameTimesNs == [14_000_000])

        deliverRefresh(observer, clock: clock, at: 48_000_000)
        deliverRefresh(observer, clock: clock, at: 64_000_000)
        clock.set(72_000_000)
        trace.recordInputSent()
        clock.set(80_000_000)
        complete(&pendingCompletion, total: 4, dropped: 0)
        #expect(trace.framePresentTimesNs == [16_000_000, 32_000_000])
        #expect(trace.summary.unmeasuredFrameCount == 2)
        #expect(trace.summary.batchedPollCount == 1)
        #expect(trace.summary.unmeasuredInputCount == 1)

        deliverRefresh(observer, clock: clock, at: 96_000_000)
        clock.set(97_000_000)
        complete(&pendingCompletion, total: 4, dropped: 0)
        deliverRefresh(observer, clock: clock, at: 112_000_000)
        clock.set(113_000_000)
        complete(&pendingCompletion, total: 5, dropped: 0)
        deliverRefresh(observer, clock: clock, at: 128_000_000)
        clock.set(129_000_000)
        complete(&pendingCompletion, total: 6, dropped: 0)

        let exported = try JSONDecoder().decode(WalkTraceExport.self, from: trace.exportJSONData())
        #expect(exported.framePresentTimesNs == [16_000_000, 32_000_000, 112_000_000, 128_000_000])
        #expect(exported.frameIntervalsNs == [16_000_000, 16_000_000])
        #expect(exported.summary.p95FrameIntervalMs == 16.0)
        #expect(exported.inputToNextFrameTimesNs == [14_000_000])
    }

    @Test("DisplayPresentationObserver quarantines fast batches, skipped refreshes, and stale flush callbacks")
    func displayPresentationObserverHandlesFastBatchesSkippedRefreshesAndFlushGenerations() {
        let clock = ManualTraceClock(startNs: 0)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        var completions: [@MainActor @Sendable (VideoPerformanceMetricsSnapshot?) -> Void] = []
        let observer = makeObserver(clock: clock, trace: trace) { completions.append($0) }

        observer.setEnabled(true)
        completions.removeFirst()(VideoPerformanceMetricsSnapshot(totalFrames: 0, droppedFrames: 0))

        deliverRefresh(observer, clock: clock, at: 16_000_000)
        clock.set(17_000_000)
        completions.removeFirst()(VideoPerformanceMetricsSnapshot(totalFrames: 2, droppedFrames: 0))
        #expect(trace.framePresentTimesNs.isEmpty)
        #expect(trace.summary.unmeasuredFrameCount == 2)
        #expect(trace.summary.batchedPollCount == 1)

        deliverRefresh(observer, clock: clock, at: 48_000_000)
        clock.set(49_000_000)
        completions.removeFirst()(VideoPerformanceMetricsSnapshot(totalFrames: 3, droppedFrames: 0))
        #expect(trace.framePresentTimesNs.isEmpty)
        #expect(trace.summary.unmeasuredFrameCount == 3)
        #expect(trace.summary.batchedPollCount == 2)

        deliverRefresh(observer, clock: clock, at: 64_000_000)
        let staleCompletion = completions.removeFirst()
        observer.syncBaselineOnFlush()
        let baselineAfterFlush = completions.removeFirst()
        clock.set(65_000_000)
        staleCompletion(VideoPerformanceMetricsSnapshot(totalFrames: 4, droppedFrames: 0))
        baselineAfterFlush(VideoPerformanceMetricsSnapshot(totalFrames: 4, droppedFrames: 0))
        #expect(trace.framePresentTimesNs.isEmpty)

        deliverRefresh(observer, clock: clock, at: 80_000_000)
        clock.set(81_000_000)
        completions.removeFirst()(VideoPerformanceMetricsSnapshot(totalFrames: 5, droppedFrames: 0))
        #expect(trace.framePresentTimesNs == [80_000_000])
    }

    @Test("DiagnosticsSettingsView throttles live summary updates and exports trace JSON on demand")
    func diagnosticsViewThrottlesLiveSummaryAndExportsOnDemand() async throws {
        let clock = ManualTraceClock(startNs: 1_000_000_000)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        let (store, _) = makeTestStore(clock: clock, trace: trace)
        trace.recordFramePresented(at: 1_000_000_000)
        #expect(trace.liveSummary.frameCount == 1)

        let invalidationCount = Mutex(0)
        withObservationTracking {
            _ = DiagnosticsSettingsView(store: store).body
        } onChange: {
            invalidationCount.withLock { $0 += 1 }
        }

        clock.set(1_016_000_000)
        trace.recordFramePresented(at: 1_016_000_000)
        #expect(invalidationCount.withLock { $0 } == 0)
        #expect(trace.liveSummary.frameCount == 1)
        #expect(trace.summary.frameCount == 2)

        clock.set(1_260_000_000)
        trace.recordFramePresented(at: 1_260_000_000)
        #expect(invalidationCount.withLock { $0 } == 1)
        #expect(trace.liveSummary.frameCount == 3)

        clock.set(1_276_000_000)
        trace.recordFramePresented(at: 1_276_000_000)
        #expect(trace.liveSummary.frameCount == 3)
        trace.setEnabled(false)
        #expect(trace.liveSummary.frameCount == 4)

        let exportCalls = Mutex(0)
        let document = WalkTraceExportDocument {
            exportCalls.withLock { $0 += 1 }
            return try trace.exportJSONData()
        }
        #expect(exportCalls.withLock { $0 } == 0)
        let data = try await document.exported(as: .json)
        #expect(exportCalls.withLock { $0 } == 1)
        let decoded = try JSONDecoder().decode(WalkTraceExport.self, from: data)
        #expect(decoded.summary.frameCount == 4)
    }

    @Test("Releasing a tracing renderer breaks the display-link retain cycle and deallocates the observer")
    func releasingTracingRendererDeallocatesDisplayLinkObserver() {
        weak var weakObserver: DisplayPresentationObserver?
        weak var weakSink: AVSampleBufferDisplaySink?
        weak var weakRenderer: HardwareVideoRenderer?
        do {
            let observer = DisplayPresentationObserver(
                loadMetrics: { _ in },
                attachDisplayLink: true,
                onPresentationEvent: { _ in }
            )
            observer.setEnabled(true)
            weakObserver = observer

            let sink = AVSampleBufferDisplaySink()
            let trace = WalkTraceRecorder(isEnabled: true)
            let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
            weakSink = sink
            weakRenderer = renderer
            _ = renderer.videoSize
        }
        #expect(weakObserver == nil)
        #expect(weakSink == nil)
        #expect(weakRenderer == nil)
    }

    private func makeObserver(
        clock: ManualTraceClock,
        trace: WalkTraceRecorder,
        capture: @escaping DisplayPresentationObserver.MetricsLoader
    ) -> DisplayPresentationObserver {
        DisplayPresentationObserver(
            loadMetrics: capture,
            nowNanoseconds: { clock.now() },
            attachDisplayLink: false,
            onPresentationEvent: { event in
                switch event {
                case let .presented(timestampNs):
                    trace.recordFramePresented(at: timestampNs)
                case let .unmeasuredBatch(frameCount, completedAtNs):
                    trace.recordUnmeasuredPresentationBatch(frameCount: frameCount, completedAtNs: completedAtNs)
                }
            }
        )
    }

    private func deliverRefresh(
        _ observer: DisplayPresentationObserver,
        clock: ManualTraceClock,
        at timestampNs: UInt64,
        frameDurationNs: UInt64 = 16_666_667
    ) {
        clock.set(timestampNs)
        observer.handleDisplayRefresh(timestampNs: timestampNs, targetTimestampNs: timestampNs + frameDurationNs)
    }

    private func complete(
        _ pending: inout (@MainActor @Sendable (VideoPerformanceMetricsSnapshot?) -> Void)?,
        total: Int,
        dropped: Int
    ) {
        let handler = pending
        pending = nil
        handler?(VideoPerformanceMetricsSnapshot(totalFrames: total, droppedFrames: dropped))
    }
}
