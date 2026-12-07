import CoreMedia
import CoreProtocol
import CryptoNoise
import Foundation
import Observation
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import VetroClient

@MainActor
private final class TraceTestDisplaySink: VideoSampleDisplaySink {
    enum EnqueueBehavior {
        case presentImmediately
        case delayPresentation
        case dropWhileReady
        case failLayer
    }

    var layerStatus: DisplayLayerStatus = .rendering
    var isReadyForDisplay = true
    var nextEnqueueBehavior: EnqueueBehavior = .presentImmediately
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    private let nowNanoseconds: () -> UInt64
    private(set) var enqueuedCount = 0
    private(set) var presentationTrackingEnabled = false
    private(set) var pendingDelayedCount = 0

    init(nowNanoseconds: @escaping () -> UInt64) {
        self.nowNanoseconds = nowNanoseconds
    }

    func setPresentationTrackingEnabled(_ enabled: Bool) {
        presentationTrackingEnabled = enabled
    }

    func enqueue(_: CMSampleBuffer) {
        enqueuedCount += 1
        let behavior = nextEnqueueBehavior
        nextEnqueueBehavior = .presentImmediately
        switch behavior {
        case .presentImmediately:
            layerStatus = .rendering
            isReadyForDisplay = true
            onPresentationEvent?(.presented(timestampNs: nowNanoseconds()))
        case .delayPresentation:
            layerStatus = .rendering
            isReadyForDisplay = true
            pendingDelayedCount += 1
        case .dropWhileReady:
            layerStatus = .rendering
            isReadyForDisplay = true
        case .failLayer:
            layerStatus = .failed
            isReadyForDisplay = false
        }
    }

    func presentDelayedFrame() {
        guard pendingDelayedCount > 0 else {
            return
        }
        pendingDelayedCount -= 1
        onPresentationEvent?(.presented(timestampNs: nowNanoseconds()))
    }

    func flushAndReset() {
        pendingDelayedCount = 0
        layerStatus = .unknown
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        pendingDelayedCount = 0
        layerStatus = .unknown
        isReadyForDisplay = false
        onReadyForDisplayChanged?(false)
    }
}

private final class ManualTraceClock: Sendable {
    private let currentNs: Mutex<UInt64>

    init(startNs: UInt64 = 0) {
        currentNs = Mutex(startNs)
    }

    func now() -> UInt64 {
        currentNs.withLock { $0 }
    }

    func advance(by deltaNs: UInt64) {
        currentNs.withLock { $0 &+= deltaNs }
    }

    func set(_ valueNs: UInt64) {
        currentNs.withLock { $0 = valueNs }
    }
}

@MainActor
@Suite("WalkTrace Recorder and Renderer Integration")
struct WalkTraceTests {
    @Test(
        "300 frames and 20 inputs match fixture p95s and export JSON [control:walk-trace-records-present-and-input]"
    )
    func records300FramesAnd20InputsWithExactP95sAndExport() throws {
        let clock = ManualTraceClock(startNs: 1_000_000_000)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink(nowNanoseconds: { clock.now() })
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)

        #expect(sink.presentationTrackingEnabled)
        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        var currentTimeNs: UInt64 = 1_000_000_000
        for frameIndex in 1 ..< 300 {
            let intervalNs = 16_000_000 + UInt64(frameIndex) * 100_000
            let nextFrameTimeNs = currentTimeNs + intervalNs
            if frameIndex <= 20 {
                let inputLeadNs = UInt64(frameIndex) * 1_000_000
                clock.set(nextFrameTimeNs - inputLeadNs)
                trace.recordInputSent()
            }
            clock.set(nextFrameTimeNs)
            let packet = try VideoFramePacket(
                surfaceRevision: 1,
                sequence: UInt64(frameIndex),
                timestampUs: 1_000_000 + UInt64(frameIndex) * 16667,
                codec: .h264,
                isKeyframe: false,
                width: deltaPacket.width,
                height: deltaPacket.height,
                payload: deltaPacket.payload
            )
            #expect(renderer.decodeFrame(packet) == .rendered(sequence: UInt64(frameIndex), isKeyframe: false))
            currentTimeNs = nextFrameTimeNs
        }

        let exportedData = try trace.exportJSONData()
        let exported = try JSONDecoder().decode(WalkTraceExport.self, from: exportedData)

        #expect(exported.latencyScope == WalkTraceExport.clientInputToNextFrameScope)
        #expect(exported.framePresentTimesNs.count == 300)
        #expect(exported.inputTimesNs.count == 20)
        #expect(exported.inputToNextFrameTimesNs.count == 20)
        #expect(exported.summary.frameCount == 300)
        #expect(exported.summary.inputCount == 20)
        #expect(exported.summary.p95FrameIntervalMs == 44.5)
        #expect(exported.summary.p95InputToNextFrameMs == 19.0)
    }

    @Test("With the walk trace off, the renderer records zero present times and zero inputs")
    func traceOffRecordsZeroSamples() throws {
        let clock = ManualTraceClock(startNs: 5_000_000)
        let trace = WalkTraceRecorder(isEnabled: false, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink(nowNanoseconds: { clock.now() })
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)

        #expect(sink.presentationTrackingEnabled == false)
        trace.recordInputSent()
        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        clock.advance(by: 16_000_000)
        #expect(renderer.decodeFrame(deltaPacket) == .rendered(sequence: 1, isKeyframe: false))

        #expect(trace.framePresentTimesNs.isEmpty)
        #expect(trace.inputTimesNs.isEmpty)
        #expect(trace.inputToNextFrameTimesNs.isEmpty)
        #expect(trace.summary.p95FrameIntervalMs == nil)
        #expect(trace.summary.p95InputToNextFrameMs == nil)
    }

    @Test("A ready sink that delays or drops frames records only actual presentation times")
    func readySinkDelayedAndDroppedFramesRecordOnlyActualPresentations() throws {
        let clock = ManualTraceClock(startNs: 10_000_000)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink(nowNanoseconds: { clock.now() })
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let (keyPacket, deltaPacket) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)

        #expect(renderer.decodeFrame(deltaPacket) == .droppedAwaitingKeyframe)
        #expect(trace.framePresentTimesNs.isEmpty)

        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))
        #expect(sink.isReadyForDisplay)
        #expect(trace.framePresentTimesNs == [10_000_000])

        clock.set(26_000_000)
        sink.nextEnqueueBehavior = .delayPresentation
        #expect(renderer.decodeFrame(deltaPacket) == .rendered(sequence: 1, isKeyframe: false))
        #expect(sink.isReadyForDisplay)
        #expect(trace.framePresentTimesNs == [10_000_000])

        clock.set(34_000_000)
        sink.presentDelayedFrame()
        #expect(trace.framePresentTimesNs == [10_000_000, 34_000_000])

        clock.set(50_000_000)
        let seq2 = try makePacket(sequence: 2, timestampUs: 1_033_333, isKeyframe: false, from: deltaPacket)
        sink.nextEnqueueBehavior = .dropWhileReady
        #expect(renderer.decodeFrame(seq2) == .rendered(sequence: 2, isKeyframe: false))
        #expect(sink.isReadyForDisplay)
        #expect(trace.framePresentTimesNs == [10_000_000, 34_000_000])

        clock.set(66_000_000)
        let seq3 = try makePacket(sequence: 3, timestampUs: 1_050_000, isKeyframe: false, from: deltaPacket)
        sink.nextEnqueueBehavior = .failLayer
        #expect(renderer.decodeFrame(seq3) == .droppedAwaitingKeyframe)
        #expect(trace.framePresentTimesNs == [10_000_000, 34_000_000])

        clock.set(82_000_000)
        let recoveryKey = try makePacket(sequence: 4, timestampUs: 1_066_667, isKeyframe: true, from: keyPacket)
        #expect(renderer.decodeFrame(recoveryKey) == .rendered(sequence: 4, isKeyframe: true))
        #expect(trace.framePresentTimesNs == [10_000_000, 34_000_000, 82_000_000])
        #expect(trace.summary.p95FrameIntervalMs == 48.0)
    }

    private func makePacket(
        sequence: UInt64,
        timestampUs: UInt64,
        isKeyframe: Bool,
        from template: VideoFramePacket
    ) throws -> VideoFramePacket {
        try VideoFramePacket(
            surfaceRevision: 1,
            sequence: sequence,
            timestampUs: timestampUs,
            codec: template.codec,
            isKeyframe: isKeyframe,
            width: template.width,
            height: template.height,
            payload: template.payload
        )
    }

    @Test("PresentationMetricsTracker emits deltas for displayed frames and zero for dropped frames")
    func presentationMetricsTrackerExcludesDroppedFramesAndSyncsBaseline() {
        var tracker = PresentationMetricsTracker()
        tracker.syncBaseline(totalFrames: 100, droppedFrames: 2)

        #expect(tracker.advance(totalFrames: 100, droppedFrames: 2) == 0)
        #expect(tracker.advance(totalFrames: 101, droppedFrames: 2) == 1)
        #expect(tracker.advance(totalFrames: 102, droppedFrames: 3) == 0)
        #expect(tracker.advance(totalFrames: 104, droppedFrames: 3) == 2)

        tracker.reset()
        tracker.syncBaseline(totalFrames: 10, droppedFrames: 0)
        #expect(tracker.advance(totalFrames: 11, droppedFrames: 1) == 0)
        #expect(tracker.advance(totalFrames: 12, droppedFrames: 1) == 1)
    }

    @Test("WorkspaceStore records both press and release timestamps for a click in the walk trace")
    func workspaceStoreRecordsBothPointerPressAndReleaseTimestamps() async throws {
        let clock = ManualTraceClock(startNs: 10_000_000)
        let trace = WalkTraceRecorder(isEnabled: true, nowNanoseconds: { clock.now() })
        let sink = TraceTestDisplaySink(nowNanoseconds: { clock.now() })
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let keychain = InMemoryClientKeychainBackend()
        let transport = ScriptedDisplayFocusTransport()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            videoRenderer: renderer,
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let display = DisplayDescriptor(
            id: 1,
            name: "Main",
            width: 1920,
            height: 1080,
            scaleFactor: 2
        )
        store.activeTransport = transport
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
        store.displayFocusState.activeOutcome = try SurfaceOutcome(
            requestID: nil,
            surfaceRevision: 1,
            surface: .display(
                DisplaySurfaceInfo(
                    displayID: 1,
                    isVirtual: false,
                    aspect: nil,
                    width: 1920,
                    height: 1080,
                    scaleFactor: 2
                )
            )
        )
        let (keyPacket, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        #expect(renderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        clock.set(100_000_000)
        await store.dispatchInputEvents([
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        ])
        clock.set(115_000_000)
        await store.dispatchInputEvents([
            .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
        ])

        #expect(trace.inputTimesNs == [100_000_000, 115_000_000])
    }
}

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
        let sink = TraceTestDisplaySink(nowNanoseconds: { clock.now() })
        let renderer = HardwareVideoRenderer(sink: sink, walkTrace: trace)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            videoRenderer: renderer,
            enableBonjour: false
        )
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
