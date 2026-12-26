#if os(macOS)
    import CoreGraphics
    import CoreMedia
    import CoreProtocol
    import CoreVideo
    import Foundation
    import RateControl
    import ScreenCaptureKit

    public enum DisplayStreamInactiveReason: Equatable, Sendable {
        case systemInactive
        case userStopped

        public static func from(streamError error: any Error) -> DisplayStreamInactiveReason {
            let nsError = error as NSError
            if nsError.domain == SCStreamErrorDomain,
               nsError.code == SCStreamError.userStopped.rawValue
               || nsError.code == SCStreamError.userDeclined.rawValue {
                return .userStopped
            }
            return .systemInactive
        }
    }

    public enum KeyframeRequestOutcome: Equatable, Sendable {
        case requested
        case inactiveSystem
        case inactiveUserStopped
    }

    struct ActivePipelineSetup {
        let ownerID: UUID?
        let streamID: UUID
        let encoder: any VideoFrameEncoder
        let controller: AdaptiveRateController
        let codec: VideoCodec
        let profile: TransportProfile
        let surfaceRevision: UInt64
        let display: DisplayDescriptor?
        let windowIdentity: WindowIdentity?
        let handler: CaptureSessionCoordinator.PacketHandler
    }

    struct InactiveStreamRecord {
        let ownerID: UUID?
        let streamID: UUID
        let reason: DisplayStreamInactiveReason
    }

    struct DisplayStreamLaunch {
        let startedEpoch: UInt64
        let ownerID: UUID?
        let streamID: UUID
        let displayID: UInt32
        let config: VideoEncoderConfiguration
        let encoder: any VideoFrameEncoder
        let onInactive: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)?
    }

    public protocol DisplayCaptureSource: Sendable {
        func listDisplays() async throws(CaptureError) -> [DisplayDescriptor]
        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
        ) async throws(CaptureError)
        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError)
        func updateCapture(streamID: UUID, configuration: VideoEncoderConfiguration) async throws(CaptureError)
        func stopCapture(streamID: UUID?) async
    }

    public extension DisplayCaptureSource {
        func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive _: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            try await startCapture(
                streamID: streamID,
                displayID: displayID,
                configuration: configuration,
                onFrame: onFrame
            )
        }

        func updateCapture(streamID _: UUID, configuration _: VideoEncoderConfiguration) async throws(CaptureError) {
            throw .streamFailed("This source cannot change a running picture")
        }
    }

    final class ScreenStreamDelegate: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        private let onFrame: @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void
        private let onInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?
        private let extractGeometry: (@Sendable (CMSampleBuffer, CVPixelBuffer) -> CapturedWindowFrameGeometry?)?

        init(
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)? = nil,
            extractGeometry: (@Sendable (CMSampleBuffer, CVPixelBuffer) -> CapturedWindowFrameGeometry?)? = nil
        ) {
            self.onFrame = onFrame
            self.onInactive = onInactive
            self.extractGeometry = extractGeometry
        }

        func stream(_: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen,
                  CMSampleBufferIsValid(sampleBuffer),
                  let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
            else {
                return
            }
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(
                   sampleBuffer,
                   createIfNecessary: false
               ) as? [[SCStreamFrameInfo: Any]],
               let statusRaw = (attachments.first?[.status] as? NSNumber)?.intValue,
               statusRaw != SCFrameStatus.complete.rawValue {
                return
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let seconds = pts.seconds.isFinite && pts.seconds >= 0 ? pts.seconds : 0
            let timestampUs = UInt64(seconds * 1_000_000)
            let geometry = extractGeometry?(sampleBuffer, imageBuffer)
            onFrame(CapturedPixelBuffer(imageBuffer), timestampUs, geometry)
        }

        func stream(_: SCStream, didStopWithError error: any Error) {
            onInactive?(.from(streamError: error))
        }

        func streamDidBecomeInactive(_: SCStream) {
            onInactive?(.systemInactive)
        }
    }

    struct RunningDisplayPicture {
        let displayID: UInt32
        var hiddenProcessID: Int32?
    }

    public actor ScreenCaptureKitSource: DisplayCaptureSource {
        private static let listAttempts = 10
        private static let listPause = Duration.milliseconds(100)

        let sampleQueue = DispatchQueue(label: "uk.co.comonad.vetro.capture.sck", qos: .userInteractive)
        var latestStreamID: UUID?
        var activeStreamID: UUID?
        var activeStream: SCStream?
        var activeDelegate: ScreenStreamDelegate?
        var activePicture: RunningDisplayPicture?

        public init() {}

        public func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
            let content = try await loadShareableContent(excludingDesktopWindows: false)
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
            try await startCapture(
                streamID: streamID,
                displayID: displayID,
                configuration: configuration,
                onFrame: onFrame,
                onInactive: { _ in }
            )
        }

        public func startCapture(
            streamID: UUID,
            displayID: UInt32,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
            onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            try await detachPreviousStream(for: streamID)
            let filter = try await displayFilter(displayID, hiding: configuration.hiddenProcessID)
            guard latestStreamID == streamID else {
                throw .encoderInvalidated
            }
            let streamConfig = Self.makeStreamConfiguration(configuration)
            let delegate = ScreenStreamDelegate(
                onFrame: { buffer, ts, _ in onFrame(buffer, ts) },
                onInactive: onInactive
            )
            try await installStream(
                streamID: streamID,
                filter: filter,
                streamConfig: streamConfig,
                delegate: delegate,
                picture: RunningDisplayPicture(
                    displayID: displayID,
                    hiddenProcessID: configuration.hiddenProcessID
                )
            )
        }

        public func updateCapture(
            streamID: UUID,
            configuration: VideoEncoderConfiguration
        ) async throws(CaptureError) {
            guard activeStreamID == streamID, let stream = activeStream else {
                throw .encoderInvalidated
            }
            if let picture = activePicture, picture.hiddenProcessID != configuration.hiddenProcessID {
                let filter = try await displayFilter(picture.displayID, hiding: configuration.hiddenProcessID)
                do {
                    try await stream.updateContentFilter(filter)
                } catch {
                    throw Self.mapError(error)
                }
                guard activeStreamID == streamID else {
                    throw .encoderInvalidated
                }
                activePicture?.hiddenProcessID = configuration.hiddenProcessID
                return
            }
            do {
                try await stream.updateConfiguration(Self.makeStreamConfiguration(configuration))
            } catch {
                throw Self.mapError(error)
            }
        }

        private func displayFilter(
            _ displayID: UInt32,
            hiding processID: Int32?
        ) async throws(CaptureError) -> SCContentFilter {
            guard let processID else {
                let content = try await loadShareableContent(excludingDesktopWindows: false)
                return try SCContentFilter(display: Self.display(displayID, in: content), excludingWindows: [])
            }
            for _ in 0 ..< Self.listAttempts {
                let content = try await loadShareableContent(
                    excludingDesktopWindows: false,
                    onScreenWindowsOnly: false
                )
                let display = try Self.display(displayID, in: content)
                if let app = content.applications.first(where: { $0.processID == processID }) {
                    return SCContentFilter(display: display, excludingApplications: [app], exceptingWindows: [])
                }
                try? await Task.sleep(for: Self.listPause)
            }
            throw .hiddenProcessNotListed(processID)
        }

        private static func display(
            _ displayID: UInt32,
            in content: SCShareableContent
        ) throws(CaptureError) -> SCDisplay {
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw .displayNotFound(displayID)
            }
            return display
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
            activePicture = nil
            activeStream = nil
            activeDelegate = nil
            activeStreamID = nil
            if let stream {
                try? await stream.stopCapture()
            }
        }

        func detachPreviousStream(for streamID: UUID) async throws(CaptureError) {
            let previousStream = activeStream
            activePicture = nil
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
        }

        func installStream(
            streamID: UUID,
            filter: SCContentFilter,
            streamConfig: SCStreamConfiguration,
            delegate: ScreenStreamDelegate,
            picture: RunningDisplayPicture? = nil
        ) async throws(CaptureError) {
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
            activePicture = picture
            activeStream = stream
            activeStreamID = streamID
        }

        func loadShareableContent(
            excludingDesktopWindows: Bool,
            onScreenWindowsOnly: Bool = true
        ) async throws(CaptureError) -> SCShareableContent {
            do {
                return try await SCShareableContent.excludingDesktopWindows(
                    excludingDesktopWindows,
                    onScreenWindowsOnly: onScreenWindowsOnly
                )
            } catch {
                throw Self.mapError(error)
            }
        }

        static func makeStreamConfiguration(_ configuration: VideoEncoderConfiguration) -> SCStreamConfiguration {
            let streamConfig = SCStreamConfiguration()
            streamConfig.width = configuration.width
            streamConfig.height = configuration.height
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(configuration.targetFPS))
            streamConfig.queueDepth = 6
            streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            streamConfig.showsCursor = configuration.showsCursor
            return streamConfig
        }

        static func displayScaleFactor(for displayID: CGDirectDisplayID) -> UInt8 {
            guard let mode = CGDisplayCopyDisplayMode(displayID), mode.width > 0 else {
                return 1
            }
            let ratio = max(1, mode.pixelWidth / mode.width)
            return UInt8(clamping: ratio)
        }

        static func mapError(_ error: any Error) -> CaptureError {
            let nsError = error as NSError
            if nsError.domain == SCStreamErrorDomain {
                if nsError.code == SCStreamError.userDeclined.rawValue {
                    return .screenRecordingPermissionDenied
                }
                if nsError.code == SCStreamError.userStopped.rawValue {
                    return .userStopped
                }
            }
            return .streamFailed(error.localizedDescription)
        }
    }
#endif
