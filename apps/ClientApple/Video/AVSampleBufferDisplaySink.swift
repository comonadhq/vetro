import AVFoundation
import CoreMedia
import Foundation
import QuartzCore

private final class NotificationObserverToken: @unchecked Sendable {
    private let token: NSObjectProtocol

    init(_ token: NSObjectProtocol) {
        self.token = token
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

@MainActor
final class AVSampleBufferDisplaySink: VideoSampleDisplaySink {
    private(set) var displayLayer: AVSampleBufferDisplayLayer
    private(set) var layerStatus = DisplayLayerStatus.unknown
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    var onDisplayLayerChanged: (() -> Void)?
    private var synchronizer: AVSampleBufferRenderSynchronizer
    private var receiver: AVSampleBufferVideoRenderer.Receiver
    private var renderingEvents: Task<Void, Never>?
    private var presentationObserver: DisplayPresentationObserver?
    private var readyObserverToken: NotificationObserverToken?
    private var isPresentationTrackingEnabled = false
    private var enqueuedSinceLastFlush = false
    private var offscreenReadinessTask: Task<Void, Never>?

    init(displayLayer: AVSampleBufferDisplayLayer = AVSampleBufferDisplayLayer()) {
        self.displayLayer = displayLayer
        synchronizer = AVSampleBufferRenderSynchronizer()
        receiver = synchronizer.sampleBufferReceiver(adding: displayLayer.sampleBufferRenderer)
        displayLayer.videoGravity = .resizeAspect
        bindDisplayLayer(displayLayer)
    }

    func setPresentationTrackingEnabled(_ enabled: Bool) {
        isPresentationTrackingEnabled = enabled
        presentationObserver?.setEnabled(enabled)
    }

    isolated deinit {
        renderingEvents?.cancel()
        offscreenReadinessTask?.cancel()
        presentationObserver?.setEnabled(false)
    }

    var isReadyForDisplay: Bool {
        guard layerStatus != .failed, enqueuedSinceLastFlush else {
            return false
        }
        if displayLayer.isReadyForDisplay {
            return true
        }
        return displayLayer.superlayer == nil && displayLayer.sampleBufferRenderer.displayedPixelBuffer() != nil
    }

    func enqueue(_ sample: ReadyVideoSample) {
        enqueuedSinceLastFlush = true
        switch receiver.enqueueImmediately(sample) {
        case .enqueued:
            layerStatus = .rendering
        case .cancelledDueToFlush:
            return
        case .enqueuedWithDecodeFailures, .cancelledDueToFlushRequiredToResume, .cancelledDueToError:
            layerStatus = .failed
            return
        @unknown default:
            layerStatus = .failed
            return
        }
        if isReadyForDisplay {
            onReadyForDisplayChanged?(true)
        } else if displayLayer.superlayer == nil {
            scheduleOffscreenReadinessCheck()
        }
    }

    func flushAndReset() {
        offscreenReadinessTask?.cancel()
        offscreenReadinessTask = nil
        enqueuedSinceLastFlush = false
        receiver.flush()
        layerStatus = .unknown
        presentationObserver?.syncBaselineOnFlush()
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        offscreenReadinessTask?.cancel()
        offscreenReadinessTask = nil
        enqueuedSinceLastFlush = false
        onReadyForDisplayChanged?(false)
        replaceDisplayLayerSynchronously()
    }

    private func bindDisplayLayer(_ layer: AVSampleBufferDisplayLayer) {
        observeRenderingEvents()
        let readyObserver = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferDisplayLayerReadyForDisplayDidChange,
            object: layer,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onReadyForDisplayChanged?(self.isReadyForDisplay)
            }
        }
        readyObserverToken = NotificationObserverToken(readyObserver)
        let presentation = DisplayPresentationObserver(renderer: layer.sampleBufferRenderer) { [weak self] event in
            self?.onPresentationEvent?(event)
        }
        presentation.setEnabled(isPresentationTrackingEnabled)
        presentationObserver = presentation
    }

    private func observeRenderingEvents() {
        let events = receiver.renderingEventsAfterFinishedEnqueuing
        renderingEvents = Task { [weak self] in
            for await event in events where !Task.isCancelled {
                switch event {
                case .didFailToDecode, .failed:
                    self?.onStatusDidFail?()
                case .requiresFlushToResumeDecoding:
                    self?.layerStatus = .failed
                @unknown default:
                    self?.layerStatus = .failed
                }
            }
        }
    }

    /// iOS 27 retains CVPixelBuffer on a flushed AVSampleBufferDisplayLayer until deallocation.
    private func replaceDisplayLayerSynchronously() {
        let previousLayer = displayLayer
        let previousSuperlayer = previousLayer.superlayer
        let previousFrame = previousLayer.frame
        let previousVideoGravity = previousLayer.videoGravity
        let previousIndex = previousSuperlayer?.sublayers?.firstIndex { $0 === previousLayer }

        presentationObserver?.setEnabled(false)
        presentationObserver = nil
        renderingEvents?.cancel()
        readyObserverToken = nil

        receiver.flush()

        let replacement = AVSampleBufferDisplayLayer()
        replacement.videoGravity = previousVideoGravity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        replacement.frame = previousFrame
        if let previousSuperlayer {
            if let previousIndex {
                previousSuperlayer.insertSublayer(replacement, at: UInt32(previousIndex))
            } else {
                previousSuperlayer.addSublayer(replacement)
            }
        }
        previousLayer.removeFromSuperlayer()
        CATransaction.commit()

        displayLayer = replacement
        synchronizer = AVSampleBufferRenderSynchronizer()
        receiver = synchronizer.sampleBufferReceiver(adding: replacement.sampleBufferRenderer)
        layerStatus = .unknown
        bindDisplayLayer(replacement)
        onDisplayLayerChanged?()
    }

    private func scheduleOffscreenReadinessCheck() {
        offscreenReadinessTask?.cancel()
        offscreenReadinessTask = Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now + .milliseconds(300)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                guard let self else {
                    return
                }
                if self.isReadyForDisplay {
                    self.onReadyForDisplayChanged?(true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
    }
}
