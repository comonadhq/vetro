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
    func enqueue(_ sample: ReadyVideoSample)
    func flushAndReset()
    func flushAndRemoveDisplayedImage()
}

extension VideoSampleDisplaySink {
    func setPresentationTrackingEnabled(_: Bool) {}
}

@MainActor
@Observable
final class HardwareVideoRenderer {
    private(set) var recoveryState: VideoRecoveryState = .awaitingKeyframe
    private(set) var renderedFrameCount = 0
    private(set) var hasRenderedFrame = false
    private(set) var droppedFramesAwaitingKeyframe = 0
    private(set) var keyframeRequestCount = 0
    private(set) var activeCodec: VideoCodec?
    private(set) var videoSize: CGSize = .zero
    private(set) var lastSequence: UInt64?
    private(set) var lastFrameTimestampUs: UInt64?
    private(set) var presentedSurfaceRevision: UInt64?
    private(set) var displayLayerRevision: UInt64 = 0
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
    var onPresentedSurfaceRevisionChanged: (() -> Void)?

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
        (sink as? AVSampleBufferDisplaySink)?.onDisplayLayerChanged = { [weak self] in
            self?.displayLayerRevision &+= 1
        }
        walkTrace.onEnabledChanged = { [weak self] enabled in
            self?.sink.setPresentationTrackingEnabled(enabled)
        }
        sink.setPresentationTrackingEnabled(walkTrace.isEnabled)
    }

    var displayLayer: AVSampleBufferDisplayLayer? {
        _ = displayLayerRevision
        return (sink as? AVSampleBufferDisplaySink)?.displayLayer
    }

    func resetForNewSession() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        recoveryState = .awaitingKeyframe
        renderedFrameCount = 0
        if hasRenderedFrame {
            hasRenderedFrame = false
        }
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

    var isWaitingForPicture: Bool {
        renderedFrameCount > 0 && presentedSurfaceRevision == nil && !surfaceAuthoritativelyUnavailable
    }

    func blankForPrivacy() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        hasRenderedFrame = false
        presentedSurfaceRevision = nil
        pendingSurfaceRevision = nil
        recoveryState = .awaitingKeyframe
    }

    func handleSceneDidBecomeActive() {
        keyframeRequestInFlight = false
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
            let sample = try converter.convert(packet)
            pendingSurfaceRevision = packet.surfaceRevision
            sink.enqueue(sample)
            if packet.isKeyframe, sink.layerStatus == .failed {
                sink.flushAndReset()
                sink.enqueue(sample)
            }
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
            if !hasRenderedFrame {
                hasRenderedFrame = true
            }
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
              pending >= minimumAcceptedSurfaceRevision,
              presentedSurfaceRevision != pending
        else {
            return
        }
        presentedSurfaceRevision = pending
        onPresentedSurfaceRevisionChanged?()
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

extension HardwareVideoRenderer {
    func present(_ sample: ReadyVideoSample, size: CGSize, surfaceRevision: UInt64) {
        let newest = max(minimumAcceptedSurfaceRevision, pendingSurfaceRevision ?? presentedSurfaceRevision ?? 0)
        guard !surfaceAuthoritativelyUnavailable, surfaceRevision >= newest else {
            return
        }
        pendingSurfaceRevision = surfaceRevision
        sink.enqueue(sample)
        guard sink.layerStatus != .failed else {
            handleDisplayLayerFailure()
            return
        }
        recoveryState = .streaming
        keyframeRequestInFlight = false
        renderedFrameCount += 1
        hasRenderedFrame = true
        videoSize = size
        reconcilePresentedSurfaceRevision()
    }
}
