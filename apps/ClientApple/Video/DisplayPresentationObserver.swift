import AVFoundation
import QuartzCore

struct VideoPerformanceMetricsSnapshot: Equatable, Sendable {
    let totalFrames: Int
    let droppedFrames: Int
}

@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: DisplayPresentationObserver?

    init(owner: DisplayPresentationObserver) {
        self.owner = owner
    }

    @objc func handleDisplayRefresh(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.handleDisplayLinkTick(link)
    }
}

@MainActor
final class DisplayPresentationObserver: NSObject {
    typealias MetricsLoader = @MainActor (@escaping @MainActor @Sendable (VideoPerformanceMetricsSnapshot?) -> Void)
        -> Void

    private struct PollWindow {
        let expectedGeneration: UInt64
        let shouldSyncBaseline: Bool
        let refreshTimestampNs: UInt64?
        let targetTimestampNs: UInt64?
        let frameDurationNs: UInt64?
    }

    private static let defaultFrameDurationNs: UInt64 = 16_666_667

    private let loadMetrics: MetricsLoader
    private let nowNanoseconds: WalkTraceRecorder.NowNanoseconds
    private let onPresentationEvent: (DisplayPresentationEvent) -> Void
    private let attachDisplayLink: Bool
    private var tracker = PresentationMetricsTracker()
    private var displayLink: CADisplayLink?
    private var isEnabled = false
    private var isLoadingMetrics = false
    private var needsBaselineSync = false
    private var skippedRefreshDuringPoll = false
    private var lastExpectedNextRefreshNs: UInt64?
    private var lastFrameDurationNs: UInt64?
    private var generation: UInt64 = 0

    convenience init(
        renderer: AVSampleBufferVideoRenderer,
        onPresentationEvent: @escaping (DisplayPresentationEvent) -> Void
    ) {
        self.init(
            loadMetrics: { [weak renderer] completion in
                guard let renderer else {
                    completion(nil)
                    return
                }
                renderer.loadVideoPerformanceMetrics { metrics in
                    let snapshot = metrics.map {
                        VideoPerformanceMetricsSnapshot(
                            totalFrames: $0.totalNumberOfFrames,
                            droppedFrames: $0.numberOfDroppedFrames
                        )
                    }
                    Task { @MainActor in
                        completion(snapshot)
                    }
                }
            },
            attachDisplayLink: true,
            onPresentationEvent: onPresentationEvent
        )
    }

    init(
        loadMetrics: @escaping MetricsLoader,
        nowNanoseconds: @escaping WalkTraceRecorder.NowNanoseconds = {
            WalkTraceRecorder.monotonicNanoseconds(fromMediaTime: CACurrentMediaTime())
        },
        attachDisplayLink: Bool = false,
        onPresentationEvent: @escaping (DisplayPresentationEvent) -> Void
    ) {
        self.loadMetrics = loadMetrics
        self.nowNanoseconds = nowNanoseconds
        self.attachDisplayLink = attachDisplayLink
        self.onPresentationEvent = onPresentationEvent
        super.init()
    }

    isolated deinit {
        displayLink?.invalidate()
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else {
            return
        }
        isEnabled = enabled
        generation &+= 1
        resetPollTimingState()
        if enabled {
            tracker.reset()
            needsBaselineSync = true
            if attachDisplayLink {
                let proxy = DisplayLinkProxy(owner: self)
                let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleDisplayRefresh(_:)))
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
            pollMetrics(refreshTimestampNs: nil, targetTimestampNs: nil, frameDurationNs: nil)
        } else {
            displayLink?.invalidate()
            displayLink = nil
            isLoadingMetrics = false
            needsBaselineSync = false
            tracker.reset()
        }
    }

    func syncBaselineOnFlush() {
        guard isEnabled else {
            return
        }
        generation &+= 1
        tracker.reset()
        resetPollTimingState()
        needsBaselineSync = true
        isLoadingMetrics = false
        pollMetrics(refreshTimestampNs: nil, targetTimestampNs: nil, frameDurationNs: nil)
    }

    func handleDisplayRefresh(timestampNs: UInt64, targetTimestampNs: UInt64) {
        guard isEnabled else {
            return
        }
        if isLoadingMetrics {
            skippedRefreshDuringPoll = true
            return
        }
        let frameDurationNs = targetTimestampNs > timestampNs
            ? targetTimestampNs - timestampNs
            : Self.defaultFrameDurationNs
        let effectiveTargetNs = timestampNs &+ frameDurationNs
        pollMetrics(
            refreshTimestampNs: timestampNs,
            targetTimestampNs: effectiveTargetNs,
            frameDurationNs: frameDurationNs
        )
    }

    fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        let timestampNs = WalkTraceRecorder.monotonicNanoseconds(fromMediaTime: link.timestamp)
        let targetTimestampNs = WalkTraceRecorder.monotonicNanoseconds(fromMediaTime: link.targetTimestamp)
        handleDisplayRefresh(timestampNs: timestampNs, targetTimestampNs: targetTimestampNs)
    }

    private func resetPollTimingState() {
        skippedRefreshDuringPoll = false
        lastExpectedNextRefreshNs = nil
        lastFrameDurationNs = nil
    }

    private func pollMetrics(
        refreshTimestampNs: UInt64?,
        targetTimestampNs: UInt64?,
        frameDurationNs: UInt64?
    ) {
        guard isEnabled, !isLoadingMetrics else {
            return
        }
        isLoadingMetrics = true
        skippedRefreshDuringPoll = false
        let window = PollWindow(
            expectedGeneration: generation,
            shouldSyncBaseline: needsBaselineSync,
            refreshTimestampNs: refreshTimestampNs,
            targetTimestampNs: targetTimestampNs,
            frameDurationNs: frameDurationNs
        )
        loadMetrics { [weak self] metrics in
            self?.handleLoadedMetrics(metrics, window: window)
        }
    }

    private func handleLoadedMetrics(
        _ metrics: VideoPerformanceMetricsSnapshot?,
        window: PollWindow
    ) {
        guard isEnabled, generation == window.expectedGeneration else {
            return
        }
        let completedAtNs = nowNanoseconds()
        let hadSkippedRefresh = skippedRefreshDuringPoll
        skippedRefreshDuringPoll = false
        isLoadingMetrics = false
        guard let metrics else {
            return
        }
        if window.shouldSyncBaseline {
            needsBaselineSync = false
            lastExpectedNextRefreshNs = window.targetTimestampNs
            lastFrameDurationNs = window.frameDurationNs
            tracker.syncBaseline(totalFrames: metrics.totalFrames, droppedFrames: metrics.droppedFrames)
            return
        }
        let wasSkippedBeforePoll = didSkipRefreshBefore(window.refreshTimestampNs)
        lastExpectedNextRefreshNs = window.targetTimestampNs
        lastFrameDurationNs = window.frameDurationNs
        let newlyPresented = tracker.advance(
            totalFrames: metrics.totalFrames,
            droppedFrames: metrics.droppedFrames
        )
        guard newlyPresented > 0 else {
            return
        }
        let wasDelayedPoll = hadSkippedRefresh || (window.targetTimestampNs.map { completedAtNs > $0 } ?? true)
        if newlyPresented == 1, !wasDelayedPoll, !wasSkippedBeforePoll, let refreshNs = window.refreshTimestampNs {
            onPresentationEvent(.presented(timestampNs: refreshNs))
        } else {
            let batchEndNs = max(completedAtNs, window.refreshTimestampNs ?? 0)
            onPresentationEvent(.unmeasuredBatch(frameCount: newlyPresented, completedAtNs: batchEndNs))
        }
    }

    private func didSkipRefreshBefore(_ refreshTimestampNs: UInt64?) -> Bool {
        guard let expectedNext = lastExpectedNextRefreshNs,
              let previousDuration = lastFrameDurationNs,
              let refreshTimestampNs
        else {
            return false
        }
        return refreshTimestampNs > expectedNext &+ (previousDuration / 2)
    }
}
