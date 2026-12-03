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
    var onStatusDidFail: (() -> Void)? { get set }
    func enqueue(_ sampleBuffer: CMSampleBuffer)
    func flushAndReset()
    func flushAndRemoveDisplayedImage()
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
    private var observerToken: NotificationObserverToken?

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

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
    }

    func flushAndReset() {
        displayLayer.sampleBufferRenderer.flush()
    }

    func flushAndRemoveDisplayedImage() {
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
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
    private var minimumAcceptedSurfaceRevision: UInt64 = 1

    private let sink: any VideoSampleDisplaySink
    private let converter = AnnexBToSampleBufferConverter()
    private var keyframeRequestInFlight = false
    var onRequestKeyframe: (() -> Void)?

    init(
        sink: any VideoSampleDisplaySink = AVSampleBufferDisplaySink(),
        onRequestKeyframe: (() -> Void)? = nil
    ) {
        self.sink = sink
        self.onRequestKeyframe = onRequestKeyframe
        sink.onStatusDidFail = { [weak self] in
            self?.handleDisplayLayerFailure()
        }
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
        minimumAcceptedSurfaceRevision = 1
    }

    func applyAuthoritativeSurfaceRevision(_ revision: UInt64) {
        if revision == 0 {
            let floor = max(minimumAcceptedSurfaceRevision, (presentedSurfaceRevision ?? 0) &+ 1)
            minimumAcceptedSurfaceRevision = floor
            presentedSurfaceRevision = nil
            sink.flushAndRemoveDisplayedImage()
            converter.reset()
            recoveryState = .awaitingKeyframe
            lastSequence = nil
            return
        }
        if revision > minimumAcceptedSurfaceRevision {
            minimumAcceptedSurfaceRevision = revision
        }
        if let presented = presentedSurfaceRevision, presented < revision {
            presentedSurfaceRevision = nil
            converter.reset()
            recoveryState = .awaitingKeyframe
            lastSequence = nil
        }
    }

    func handleDisplayLayerFailure() {
        sink.flushAndReset()
        converter.reset()
        presentedSurfaceRevision = nil
        recoveryState = .recoveringAfterFailure
        requestKeyframeIfNeeded()
    }

    func handleSceneDidEnterBackground() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        presentedSurfaceRevision = nil
        recoveryState = .awaitingKeyframe
    }

    func blankForPrivacy() {
        sink.flushAndRemoveDisplayedImage()
        converter.reset()
        presentedSurfaceRevision = nil
        recoveryState = .awaitingKeyframe
    }

    func handleSceneDidBecomeActive() {
        if sink.layerStatus == .failed {
            handleDisplayLayerFailure()
        } else if recoveryState != .streaming {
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
            return .droppedAwaitingKeyframe
        }
        return enqueueDecodedSample(packet)
    }

    private func shouldDropForSurfaceRevision(_ packet: VideoFramePacket) -> Bool {
        if packet.surfaceRevision < minimumAcceptedSurfaceRevision {
            droppedFramesAwaitingKeyframe += 1
            return true
        }
        guard let presented = presentedSurfaceRevision else {
            return false
        }
        if packet.surfaceRevision < presented {
            droppedFramesAwaitingKeyframe += 1
            return true
        }
        if packet.surfaceRevision > presented {
            guard packet.isKeyframe else {
                recoveryState = .awaitingKeyframe
                droppedFramesAwaitingKeyframe += 1
                requestKeyframeIfNeeded()
                return true
            }
            converter.reset()
            lastSequence = nil
        }
        return false
    }

    private func enqueueDecodedSample(_ packet: VideoFramePacket) -> VideoDecodeOutcome {
        do {
            let sampleBuffer = try converter.convert(packet)
            sink.enqueue(sampleBuffer)
            if sink.layerStatus == .failed {
                handleDisplayLayerFailure()
                return .droppedAwaitingKeyframe
            }
            recoveryState = .streaming
            keyframeRequestInFlight = false
            renderedFrameCount += 1
            activeCodec = packet.codec
            videoSize = CGSize(width: Int(packet.width), height: Int(packet.height))
            lastSequence = packet.sequence
            lastFrameTimestampUs = packet.timestampUs
            presentedSurfaceRevision = packet.surfaceRevision
            return .rendered(sequence: packet.sequence, isKeyframe: packet.isKeyframe)
        } catch {
            handleDisplayLayerFailure()
            return .failed(error)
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
