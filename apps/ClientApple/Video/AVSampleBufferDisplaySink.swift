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
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    var onDisplayLayerChanged: (() -> Void)?
    private var presentationObserver: DisplayPresentationObserver?
    private var observerToken: NotificationObserverToken?
    private var readyObserverToken: NotificationObserverToken?
    private var isPresentationTrackingEnabled = false
    private var flushGeneration: UInt64 = 0
    private var enqueuedSinceLastFlush = false
    private var offscreenReadinessTask: Task<Void, Never>?

    init(displayLayer: AVSampleBufferDisplayLayer = AVSampleBufferDisplayLayer()) {
        self.displayLayer = displayLayer
        displayLayer.videoGravity = .resizeAspect
        bindDisplayLayer(displayLayer)
    }

    func setPresentationTrackingEnabled(_ enabled: Bool) {
        isPresentationTrackingEnabled = enabled
        presentationObserver?.setEnabled(enabled)
    }

    isolated deinit {
        offscreenReadinessTask?.cancel()
        presentationObserver?.setEnabled(false)
    }

    var layerStatus: DisplayLayerStatus {
        switch displayLayer.sampleBufferRenderer.status {
        case .unknown:
            .unknown
        case .rendering:
            .rendering
        case .failed:
            .failed
        @unknown default:
            .failed
        }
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

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        enqueuedSinceLastFlush = true
        displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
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
        displayLayer.sampleBufferRenderer.flush()
        presentationObserver?.syncBaselineOnFlush()
        onReadyForDisplayChanged?(false)
    }

    func flushAndRemoveDisplayedImage() {
        offscreenReadinessTask?.cancel()
        offscreenReadinessTask = nil
        flushGeneration &+= 1
        enqueuedSinceLastFlush = false
        onReadyForDisplayChanged?(false)
        replaceDisplayLayerSynchronously()
    }

    private func bindDisplayLayer(_ layer: AVSampleBufferDisplayLayer) {
        let renderer = layer.sampleBufferRenderer
        let observer = NotificationCenter.default.addObserver(
            forName: AVSampleBufferVideoRenderer.didFailToDecodeNotification,
            object: renderer,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onStatusDidFail?()
            }
        }
        observerToken = NotificationObserverToken(observer)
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
        let presentation = DisplayPresentationObserver(renderer: renderer) { [weak self] event in
            self?.onPresentationEvent?(event)
        }
        presentation.setEnabled(isPresentationTrackingEnabled)
        presentationObserver = presentation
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
        observerToken = nil
        readyObserverToken = nil

        previousLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)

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
        bindDisplayLayer(replacement)
        onDisplayLayerChanged?()
    }

    private func scheduleOffscreenReadinessCheck() {
        offscreenReadinessTask?.cancel()
        let generation = flushGeneration
        offscreenReadinessTask = Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now + .milliseconds(300)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                guard let self, self.flushGeneration == generation else {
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
