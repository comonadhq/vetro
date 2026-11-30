#if os(macOS)
    import CoreGraphics
    import CoreMedia
    import CoreProtocol
    import CoreVideo
    import Foundation
    import ScreenCaptureKit

    public protocol DisplayCaptureSource: Sendable {
        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor]
        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError)
        func stopCapture(streamID: UUID?) async
    }

    private final class ScreenStreamDelegate: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        private let onFrame: @Sendable (CapturedPixelBuffer, UInt64) -> Void

        init(onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void) {
            self.onFrame = onFrame
        }

        func stream(_: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen,
                  CMSampleBufferIsValid(sampleBuffer),
                  let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
            else {
                return
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let seconds = pts.seconds.isFinite && pts.seconds >= 0 ? pts.seconds : 0
            let timestampUs = UInt64(seconds * 1_000_000)
            onFrame(CapturedPixelBuffer(imageBuffer), timestampUs)
        }
    }

    public actor ScreenCaptureKitSource: DisplayCaptureSource {
        private let sampleQueue = DispatchQueue(label: "uk.co.comonad.vetro.capture.sck", qos: .userInteractive)
        private var latestStreamID: UUID?
        private var activeStreamID: UUID?
        private var activeStream: SCStream?
        private var activeDelegate: ScreenStreamDelegate?

        public init() {}

        public func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            let content = try await loadShareableContent()
            return content.displays.enumerated().map { index, display in
                let scale = Self.displayScaleFactor(for: display.displayID)
                return DisplayDescriptor(
                    id: display.displayID,
                    name: "Display \(index + 1)",
                    width: UInt16(clamping: display.width),
                    height: UInt16(clamping: display.height),
                    scaleFactor: scale
                )
            }
        }

        public func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError) {
            let previousStream = activeStream
            activeStream = nil
            activeDelegate = nil
            activeStreamID = nil
            latestStreamID = streamID
            if let previousStream {
                try? await previousStream.stopCapture()
            }
            guard latestStreamID == streamID else {
                throw .encoderInvalidated
            }
            let content = try await loadShareableContent()
            guard latestStreamID == streamID else {
                throw .encoderInvalidated
            }
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw .displayNotFound(displayID)
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let streamConfig = SCStreamConfiguration()
            streamConfig.width = configuration.width
            streamConfig.height = configuration.height
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(configuration.targetFPS))
            streamConfig.queueDepth = 2
            streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            streamConfig.showsCursor = true

            let delegate = ScreenStreamDelegate(onFrame: onFrame)
            let stream = SCStream(filter: filter, configuration: streamConfig, delegate: delegate)
            do {
                try stream.addStreamOutput(delegate, type: .screen, sampleHandlerQueue: sampleQueue)
                try await stream.startCapture()
            } catch {
                throw Self.mapError(error)
            }
            guard latestStreamID == streamID else {
                try? await stream.stopCapture()
                throw .encoderInvalidated
            }
            activeDelegate = delegate
            activeStream = stream
            activeStreamID = streamID
        }

        public func stopCapture(streamID: UUID?) async {
            if let streamID {
                if latestStreamID == streamID {
                    latestStreamID = nil
                }
                guard activeStreamID == streamID else {
                    return
                }
            } else {
                latestStreamID = nil
            }
            let stream = activeStream
            activeStream = nil
            activeDelegate = nil
            activeStreamID = nil
            if let stream {
                try? await stream.stopCapture()
            }
        }

        private func loadShareableContent() async throws(CaptureError) -> SCShareableContent {
            do {
                return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            } catch {
                throw Self.mapError(error)
            }
        }

        private static func displayScaleFactor(for displayID: CGDirectDisplayID) -> UInt8 {
            guard let mode = CGDisplayCopyDisplayMode(displayID), mode.width > 0 else {
                return 1
            }
            let ratio = max(1, mode.pixelWidth / mode.width)
            return UInt8(clamping: ratio)
        }

        private static func mapError(_ error: any Error) -> CaptureError {
            let nsError = error as NSError
            if nsError.domain == SCStreamErrorDomain,
               nsError.code == SCStreamError.userDeclined.rawValue {
                return .screenRecordingPermissionDenied
            }
            return .streamFailed(error.localizedDescription)
        }
    }
#endif
