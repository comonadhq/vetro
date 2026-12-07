import AVFoundation
import CoreGraphics
import CoreMedia
import CoreProtocol
import Foundation
import Observation

enum DisplayLayerStatus: Equatable, Sendable {
    case unknown
    case rendering
    case failed
}

enum VideoRecoveryState: Equatable, Sendable {
    case awaitingKeyframe
    case streaming
    case recoveringAfterFailure
}

enum VideoDecodeOutcome: Equatable, Sendable {
    case rendered(sequence: UInt64, isKeyframe: Bool)
    case droppedAwaitingKeyframe
    case failed(VideoDecodeError)
}

@MainActor
protocol VideoSampleDisplaySink: AnyObject {
    var layerStatus: DisplayLayerStatus { get }
    var isReadyForDisplay: Bool { get }
    var onStatusDidFail: (() -> Void)? { get set }
    var onReadyForDisplayChanged: ((Bool) -> Void)? { get set }
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)? { get set }
    func setPresentationTrackingEnabled(_ enabled: Bool)
    func enqueue(_ sampleBuffer: CMSampleBuffer)
    func flushAndReset()
    func flushAndRemoveDisplayedImage()
}

extension VideoSampleDisplaySink {
    func setPresentationTrackingEnabled(_: Bool) {}
}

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
    let displayLayer: AVSampleBufferDisplayLayer
    var onStatusDidFail: (() -> Void)?
    var onReadyForDisplayChanged: ((Bool) -> Void)?
    var onPresentationEvent: ((DisplayPresentationEvent) -> Void)?
    private var presentationObserver: DisplayPresentationObserver?
    private var observerToken: NotificationObserverToken?
    private var readyObserverToken: NotificationObserverToken?
    private var pendingFlushGeneration: UInt64 = 0
    private var completedFlushGeneration: UInt64 = 0
    private var enqueuedSinceLastFlush = false
    private var offscreenReadinessTask: Task<Void, Never>?

    init(displayLayer: AVSampleBufferDisplayLayer = AVSampleBufferDisplayLayer()) {
        self.displayLayer = displayLayer
        displayLayer.videoGravity = .resizeAspect
        let renderer = displayLayer.sampleBufferRenderer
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
            object: displayLayer,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onReadyForDisplayChanged?(self.isReadyForDisplay)
            }
        }
        readyObserverToken = NotificationObserverToken(readyObserver)
        presentationObserver = DisplayPresentationObserver(renderer: renderer) { [weak self] event in
            self?.onPresentationEvent?(event)
        }
    }

    func setPresentationTrackingEnabled(_ enabled: Bool) {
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
        guard layerStatus != .failed,
              enqueuedSinceLastFlush,
              completedFlushGeneration == pendingFlushGeneration
        else {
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
        pendingFlushGeneration &+= 1
        let generation = pendingFlushGeneration
        enqueuedSinceLastFlush = false
        onReadyForDisplayChanged?(false)
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleFlushCompleted(generation: generation)
            }
        }
        presentationObserver?.syncBaselineOnFlush()
    }

    private func handleFlushCompleted(generation: UInt64) {
        if generation > completedFlushGeneration {
            completedFlushGeneration = generation
        }
        if isReadyForDisplay {
            onReadyForDisplayChanged?(true)
        } else if enqueuedSinceLastFlush, displayLayer.superlayer == nil {
            scheduleOffscreenReadinessCheck()
        }
    }

    private func scheduleOffscreenReadinessCheck() {
        offscreenReadinessTask?.cancel()
        let generation = pendingFlushGeneration
        offscreenReadinessTask = Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now + .milliseconds(300)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                guard let self, self.pendingFlushGeneration == generation else {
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

@MainActor
@Observable
final class HardwareVideoRenderer {
    private(set) var recoveryState: VideoRecoveryState = .awaitingKeyframe
    private(set) var renderedFrameCount = 0
    private(set) var droppedFramesAwaitingKeyframe = 0
    private(set) var keyframeRequestCount = 0
    private(set) var activeCodec: VideoCodec?
    private(set) var videoSize: CGSize = .zero
    private(set) var lastSequence: UInt64?
    private(set) var lastFrameTimestampUs: UInt64?
    private(set) var presentedSurfaceRevision: UInt64?
    private var pendingSurfaceRevision: UInt64?
    private var minimumAcceptedSurfaceRevision: UInt64 = 1
    private var lastAuthoritativeNonZeroRevision: UInt64 = 0
    private var flushedEarlySurfaceRevision: UInt64 = 0
    private var surfaceAuthoritativelyUnavailable = false
    private var pendingKeyframeAfterUnavailable = false

    private let sink: any VideoSampleDisplaySink
    private let converter = AnnexBToSampleBufferConverter()
    let walkTrace: WalkTraceRecorder
    private var keyframeRequestInFlight = false
    var onRequestKeyframe: (() -> Void)?

    init(
        sink: any VideoSampleDisplaySink = AVSampleBufferDisplaySink(),
        walkTrace: WalkTraceRecorder = WalkTraceRecorder(),
        onRequestKeyframe: (() -> Void)? = nil
    ) {
        self.sink = sink
        self.walkTrace = walkTrace
        self.onRequestKeyframe = onRequestKeyframe
        sink.onStatusDidFail = { [weak self] in
            self?.handleDisplayLayerFailure()
        }
        sink.onReadyForDisplayChanged = { [weak self] isReady in
            self?.handleReadyForDisplayChanged(isReady)
        }
        sink.onPresentationEvent = { [weak self] event in
            self?.handlePresentationEvent(event)
        }
        walkTrace.onEnabledChanged = { [weak self] enabled in
            self?.sink.setPresentationTrackingEnabled(enabled)
        }
        sink.setPresentationTrackingEnabled(walkTrace.isEnabled)
    }

    var displayLayer: AVSampleBufferDisplayLayer? {
        (sink as? AVSampleBufferDisplaySink)?.displayLayer
    }

    func resetForNewSession() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        recoveryState = .awaitingKeyframe
        renderedFrameCount = 0
        droppedFramesAwaitingKeyframe = 0
        keyframeRequestCount = 0
        keyframeRequestInFlight = false
        activeCodec = nil
        videoSize = .zero
        lastSequence = nil
        lastFrameTimestampUs = nil
        presentedSurfaceRevision = nil
        pendingSurfaceRevision = nil
        minimumAcceptedSurfaceRevision = 1
        lastAuthoritativeNonZeroRevision = 0
        flushedEarlySurfaceRevision = 0
        surfaceAuthoritativelyUnavailable = false
        pendingKeyframeAfterUnavailable = false
    }

    func applyAuthoritativeSurfaceRevision(_ revision: UInt64) {
        if revision == 0 {
            let nextAuthoritative = lastAuthoritativeNonZeroRevision < .max
                ? lastAuthoritativeNonZeroRevision + 1
                : .max
            let floor = max(minimumAcceptedSurfaceRevision, nextAuthoritative)
            if let current = pendingSurfaceRevision ?? presentedSurfaceRevision, current >= floor {
                flushedEarlySurfaceRevision = max(flushedEarlySurfaceRevision, current)
            }
            surfaceAuthoritativelyUnavailable = true
            minimumAcceptedSurfaceRevision = floor
            presentedSurfaceRevision = nil
            pendingSurfaceRevision = nil
            sink.flushAndRemoveDisplayedImage()
            converter.reset()
            recoveryState = .awaitingKeyframe
            lastSequence = nil
            keyframeRequestInFlight = false
            return
        }
        let wasUnavailable = surfaceAuthoritativelyUnavailable
        let needsDeferredRecoveryKeyframe = pendingKeyframeAfterUnavailable
        surfaceAuthoritativelyUnavailable = false
        pendingKeyframeAfterUnavailable = false
        if wasUnavailable {
            keyframeRequestInFlight = false
        }
        if revision > lastAuthoritativeNonZeroRevision {
            lastAuthoritativeNonZeroRevision = revision
        }
        if revision > minimumAcceptedSurfaceRevision {
            minimumAcceptedSurfaceRevision = revision
        }
        if let current = pendingSurfaceRevision ?? presentedSurfaceRevision, current < revision {
            presentedSurfaceRevision = nil
            pendingSurfaceRevision = nil
            sink.flushAndRemoveDisplayedImage()
            converter.reset()
            recoveryState = .awaitingKeyframe
            lastSequence = nil
            keyframeRequestInFlight = false
        } else if pendingSurfaceRevision == nil,
                  presentedSurfaceRevision == nil,
                  flushedEarlySurfaceRevision >= revision || needsDeferredRecoveryKeyframe {
            flushedEarlySurfaceRevision = 0
            requestKeyframeIfNeeded()
        }
    }

    func handleDisplayLayerFailure() {
        sink.flushAndReset()
        converter.reset()
        presentedSurfaceRevision = nil
        pendingSurfaceRevision = nil
        recoveryState = .recoveringAfterFailure
        if surfaceAuthoritativelyUnavailable {
            pendingKeyframeAfterUnavailable = true
        } else {
            requestKeyframeIfNeeded()
        }
    }

    func handleSceneDidEnterBackground() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        presentedSurfaceRevision = nil
        pendingSurfaceRevision = nil
        recoveryState = .awaitingKeyframe
    }

    func blankForPrivacy() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        presentedSurfaceRevision = nil
        pendingSurfaceRevision = nil
        recoveryState = .awaitingKeyframe
    }

    func handleSceneDidBecomeActive() {
        if sink.layerStatus == .failed {
            handleDisplayLayerFailure()
        } else if !surfaceAuthoritativelyUnavailable, recoveryState != .streaming {
            requestKeyframeIfNeeded()
        }
    }

    func renderStream(_ packet: VideoFramePacket) throws(ProtocolError) {
        let outcome = decodeFrame(packet)
        if case let .failed(error) = outcome {
            throw .valueOutOfRange("video decode failed: \(error)")
        }
    }

    func decodeFrame(_ packet: VideoFramePacket) -> VideoDecodeOutcome {
        if sink.layerStatus == .failed {
            handleDisplayLayerFailure()
        }
        if shouldDropForSurfaceRevision(packet) {
            return .droppedAwaitingKeyframe
        }
        if let previousSequence = lastSequence,
           !packet.isKeyframe,
           packet.sequence != previousSequence &+ 1 {
            recoveryState = .awaitingKeyframe
            droppedFramesAwaitingKeyframe += 1
            requestKeyframeIfNeeded()
            return .droppedAwaitingKeyframe
        }
        if recoveryState != .streaming, !packet.isKeyframe {
            droppedFramesAwaitingKeyframe += 1
            requestKeyframeIfNeeded()
            return .droppedAwaitingKeyframe
        }
        return enqueueDecodedSample(packet)
    }

    private func shouldDropForSurfaceRevision(_ packet: VideoFramePacket) -> Bool {
        if surfaceAuthoritativelyUnavailable {
            if packet.surfaceRevision >= minimumAcceptedSurfaceRevision {
                flushedEarlySurfaceRevision = max(flushedEarlySurfaceRevision, packet.surfaceRevision)
            }
            droppedFramesAwaitingKeyframe += 1
            return true
        }
        if packet.surfaceRevision < minimumAcceptedSurfaceRevision {
            droppedFramesAwaitingKeyframe += 1
            return true
        }
        guard let current = pendingSurfaceRevision ?? presentedSurfaceRevision else {
            return false
        }
        if packet.surfaceRevision < current {
            droppedFramesAwaitingKeyframe += 1
            return true
        }
        if packet.surfaceRevision > current {
            guard packet.isKeyframe else {
                recoveryState = .awaitingKeyframe
                droppedFramesAwaitingKeyframe += 1
                requestKeyframeIfNeeded()
                return true
            }
            presentedSurfaceRevision = nil
            pendingSurfaceRevision = nil
            sink.flushAndRemoveDisplayedImage()
            converter.reset()
            lastSequence = nil
        }
        return false
    }

    private func enqueueDecodedSample(_ packet: VideoFramePacket) -> VideoDecodeOutcome {
        do {
            let sampleBuffer = try converter.convert(packet)
            pendingSurfaceRevision = packet.surfaceRevision
            sink.enqueue(sampleBuffer)
            if sink.layerStatus == .failed {
                handleDisplayLayerFailure()
                return .droppedAwaitingKeyframe
            }
            recoveryState = .streaming
            keyframeRequestInFlight = false
            if packet.surfaceRevision >= flushedEarlySurfaceRevision {
                flushedEarlySurfaceRevision = 0
            }
            renderedFrameCount += 1
            activeCodec = packet.codec
            videoSize = CGSize(width: Int(packet.width), height: Int(packet.height))
            lastSequence = packet.sequence
            lastFrameTimestampUs = packet.timestampUs
            reconcilePresentedSurfaceRevision()
            return .rendered(sequence: packet.sequence, isKeyframe: packet.isKeyframe)
        } catch {
            handleDisplayLayerFailure()
            return .failed(error)
        }
    }

    private func handleReadyForDisplayChanged(_ isReady: Bool) {
        guard isReady else {
            return
        }
        reconcilePresentedSurfaceRevision()
    }

    private func reconcilePresentedSurfaceRevision() {
        guard sink.layerStatus != .failed,
              sink.isReadyForDisplay,
              let pending = pendingSurfaceRevision,
              pending >= minimumAcceptedSurfaceRevision
        else {
            return
        }
        presentedSurfaceRevision = pending
    }

    private func handlePresentationEvent(_ event: DisplayPresentationEvent) {
        switch event {
        case let .presented(timestampNs):
            walkTrace.recordFramePresented(at: timestampNs)
        case let .unmeasuredBatch(frameCount, completedAtNs):
            walkTrace.recordUnmeasuredPresentationBatch(frameCount: frameCount, completedAtNs: completedAtNs)
        }
    }

    private func requestKeyframeIfNeeded() {
        guard !keyframeRequestInFlight else {
            return
        }
        keyframeRequestInFlight = true
        keyframeRequestCount += 1
        onRequestKeyframe?()
    }
}
