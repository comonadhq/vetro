import AVFoundation
import QuartzCore

@MainActor
final class DisplayPresentationObserver: NSObject {
    private let renderer: AVSampleBufferVideoRenderer
    private let onFramePresented: () -> Void
    private var tracker = PresentationMetricsTracker()
    private var displayLink: CADisplayLink?
    private var isEnabled = false
    private var isLoadingMetrics = false
    private var needsBaselineSync = false
    private var generation: UInt64 = 0

    init(
        renderer: AVSampleBufferVideoRenderer,
        onFramePresented: @escaping () -> Void
    ) {
        self.renderer = renderer
        self.onFramePresented = onFramePresented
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
        if enabled {
            tracker.reset()
            needsBaselineSync = true
            let link = CADisplayLink(target: self, selector: #selector(handleDisplayRefresh))
            link.add(to: .main, forMode: .common)
            displayLink = link
            pollMetrics()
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
        needsBaselineSync = true
        isLoadingMetrics = false
        pollMetrics()
    }

    @objc private func handleDisplayRefresh() {
        pollMetrics()
    }

    private func pollMetrics() {
        guard isEnabled, !isLoadingMetrics else {
            return
        }
        isLoadingMetrics = true
        let expectedGeneration = generation
        let shouldSyncBaseline = needsBaselineSync
        renderer.loadVideoPerformanceMetrics { [weak self] metrics in
            Task { @MainActor [weak self] in
                self?.handleLoadedMetrics(
                    metrics,
                    expectedGeneration: expectedGeneration,
                    shouldSyncBaseline: shouldSyncBaseline
                )
            }
        }
    }

    private func handleLoadedMetrics(
        _ metrics: AVVideoPerformanceMetrics?,
        expectedGeneration: UInt64,
        shouldSyncBaseline: Bool
    ) {
        guard isEnabled, generation == expectedGeneration else {
            return
        }
        isLoadingMetrics = false
        guard let metrics else {
            return
        }
        if shouldSyncBaseline {
            needsBaselineSync = false
            tracker.syncBaseline(
                totalFrames: metrics.totalNumberOfFrames,
                droppedFrames: metrics.numberOfDroppedFrames
            )
            return
        }
        let newlyPresented = tracker.advance(
            totalFrames: metrics.totalNumberOfFrames,
            droppedFrames: metrics.numberOfDroppedFrames
        )
        for _ in 0 ..< newlyPresented {
            onFramePresented()
        }
    }
}
