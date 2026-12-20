#if os(macOS)
    import CoreGraphics
    import CoreMedia
    import CoreProtocol
    import CoreVideo
    import Foundation
    import InputEngine
    import RateControl
    import ScreenCaptureKit
    import Synchronization

    public struct CaptureSurfaceReceipt: Equatable, Sendable {
        public let surface: SurfaceDescriptor
        public let token: SurfaceToken
        public let streamID: UUID

        public init(surface: SurfaceDescriptor, token: SurfaceToken, streamID: UUID = UUID()) {
            self.surface = surface
            self.token = token
            self.streamID = streamID
        }
    }

    public struct DisplaySurfaceStartRequest: Sendable {
        public let ownerID: UUID
        public let streamID: UUID
        public let displayID: UInt32?
        public let isVirtual: Bool
        public let aspect: DisplayAspect?
        public let codec: VideoCodec
        public let profile: TransportProfile
        public let boundsResolver: @Sendable (UInt32) -> DisplayBounds?
        public let onDisplayInactive: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)?

        public init(
            ownerID: UUID,
            streamID: UUID = UUID(),
            displayID: UInt32?,
            isVirtual: Bool = false,
            aspect: DisplayAspect? = nil,
            codec: VideoCodec = .hevc,
            profile: TransportProfile = .localNetwork,
            boundsResolver: @escaping @Sendable (UInt32) -> DisplayBounds?,
            onDisplayInactive: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)? = nil
        ) {
            self.ownerID = ownerID
            self.streamID = streamID
            self.displayID = displayID
            self.isVirtual = isVirtual
            self.aspect = aspect
            self.codec = codec
            self.profile = profile
            self.boundsResolver = boundsResolver
            self.onDisplayInactive = onDisplayInactive
        }
    }

    public struct WindowSurfaceCallbacks: Sendable {
        public let onWindowInactive: @Sendable (UUID, UUID) async -> Void
        public let onWindowInactiveWithReason: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)?
        public let onWindowGeometryChanged: @Sendable (UUID, UUID, CapturedWindowFrameGeometry) async -> Void

        public init(
            onWindowInactive: @escaping @Sendable (UUID, UUID) async -> Void,
            onWindowInactiveWithReason: (@Sendable (UUID, UUID, DisplayStreamInactiveReason) async -> Void)? = nil,
            onWindowGeometryChanged: @escaping @Sendable (UUID, UUID, CapturedWindowFrameGeometry) async -> Void
        ) {
            self.onWindowInactive = onWindowInactive
            self.onWindowInactiveWithReason = onWindowInactiveWithReason
            self.onWindowGeometryChanged = onWindowGeometryChanged
        }
    }

    public struct WindowSurfaceStartRequest: Sendable {
        public let ownerID: UUID
        public let streamID: UUID
        public let entry: AdvertisedWindowEntry
        public let codec: VideoCodec
        public let profile: TransportProfile
        public let callbacks: WindowSurfaceCallbacks

        public init(
            ownerID: UUID,
            streamID: UUID = UUID(),
            entry: AdvertisedWindowEntry,
            codec: VideoCodec = .hevc,
            profile: TransportProfile = .localNetwork,
            callbacks: WindowSurfaceCallbacks
        ) {
            self.ownerID = ownerID
            self.streamID = streamID
            self.entry = entry
            self.codec = codec
            self.profile = profile
            self.callbacks = callbacks
        }
    }

    public struct CapturedWindowFrameGeometry: Equatable, Sendable {
        public let windowFrameGlobalPoints: SurfaceRect
        public let contentInWindowPoints: SurfaceRect
        public let contentInVideoPixels: SurfaceRect
        public let videoSize: ViewportPixels

        public init(
            windowFrameGlobalPoints: SurfaceRect,
            contentInWindowPoints: SurfaceRect,
            contentInVideoPixels: SurfaceRect,
            videoSize: ViewportPixels
        ) {
            self.windowFrameGlobalPoints = windowFrameGlobalPoints
            self.contentInWindowPoints = contentInWindowPoints
            self.contentInVideoPixels = contentInVideoPixels
            self.videoSize = videoSize
        }

        public func makeInputGeometry(
            identity: WindowIdentity,
            surface: SurfaceToken
        ) throws(ProtocolError) -> WindowInputGeometry {
            try WindowInputGeometry(
                identity: identity,
                surface: surface,
                windowFrameGlobalPoints: windowFrameGlobalPoints,
                contentInWindowPoints: contentInWindowPoints,
                contentInVideoPixels: contentInVideoPixels,
                videoSize: videoSize
            )
        }
    }

    public struct AdvertisedWindowEntry: Equatable, Sendable {
        public let descriptor: WindowDescriptor
        public let windowFrameGlobalPoints: SurfaceRect
        public let scaleFactor: UInt8

        public init(descriptor: WindowDescriptor, windowFrameGlobalPoints: SurfaceRect, scaleFactor: UInt8) {
            self.descriptor = descriptor
            self.windowFrameGlobalPoints = windowFrameGlobalPoints
            self.scaleFactor = scaleFactor
        }
    }

    public protocol WindowCaptureSource: Sendable {
        func listWindows(catalogRevision: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry]
        func startWindowCapture(
            streamID: UUID,
            identity: WindowIdentity,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive: @escaping @Sendable () -> Void
        ) async throws(CaptureError)
        func startWindowCapture(
            streamID: UUID,
            identity: WindowIdentity,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError)
    }

    public extension WindowCaptureSource {
        func startWindowCapture(
            streamID: UUID,
            identity: WindowIdentity,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            try await startWindowCapture(
                streamID: streamID,
                identity: identity,
                configuration: configuration,
                onFrame: onFrame,
                onInactive: { onInactiveWithReason(.systemInactive) }
            )
        }
    }

    extension ScreenCaptureKitSource: WindowCaptureSource {
        public func listWindows(catalogRevision: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            let content = try await loadShareableContent(excludingDesktopWindows: true)
            var entries: [AdvertisedWindowEntry] = []
            for window in content.windows where entries.count < ControlMessage.maxWindows {
                guard let entry = Self.makeWindowEntry(window, catalogRevision: catalogRevision) else {
                    continue
                }
                entries.append(entry)
            }
            return entries
        }

        public func startWindowCapture(
            streamID: UUID,
            identity: WindowIdentity,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactive: @escaping @Sendable () -> Void
        ) async throws(CaptureError) {
            try await startWindowCapture(
                streamID: streamID,
                identity: identity,
                configuration: configuration,
                onFrame: onFrame,
                onInactiveWithReason: { _ in onInactive() }
            )
        }

        public func startWindowCapture(
            streamID: UUID,
            identity: WindowIdentity,
            configuration: VideoEncoderConfiguration,
            onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
            onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
        ) async throws(CaptureError) {
            try await detachPreviousStream(for: streamID)
            let content = try await loadShareableContent(excludingDesktopWindows: true)
            guard latestStreamID == streamID else {
                throw .encoderInvalidated
            }
            guard let window = content.windows.first(where: {
                $0.windowID == identity.windowID
                    && $0.owningApplication?.processID == identity.ownerPID
                    && $0.isOnScreen
            }) else {
                throw .windowNotFound(identity.windowID)
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let streamConfig = Self.makeStreamConfiguration(configuration)
            let fallbackFrame = window.frame
            let delegate = ScreenStreamDelegate(
                onFrame: onFrame,
                onInactive: onInactiveWithReason,
                extractGeometry: { sampleBuffer, pixelBuffer in
                    Self.extractWindowGeometry(
                        sampleBuffer: sampleBuffer,
                        pixelBuffer: pixelBuffer,
                        fallbackWindowFrame: fallbackFrame
                    )
                }
            )
            try await installStream(
                streamID: streamID,
                filter: filter,
                streamConfig: streamConfig,
                delegate: delegate
            )
        }

        private static func makeWindowEntry(
            _ window: SCWindow,
            catalogRevision: UInt64
        ) -> AdvertisedWindowEntry? {
            guard window.windowLayer == 0,
                  window.isOnScreen,
                  window.frame.width >= 32,
                  window.frame.height >= 32,
                  let app = window.owningApplication,
                  app.processID > 0,
                  window.windowID > 0
            else {
                return nil
            }
            let appName = truncateUTF8(app.applicationName, maxBytes: WindowDescriptor.maxApplicationNameBytes)
            guard !appName.isEmpty else {
                return nil
            }
            let rawTitle = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = truncateUTF8(rawTitle.isEmpty ? appName : rawTitle, maxBytes: WindowDescriptor.maxTitleBytes)
            let bundleID = app.bundleIdentifier.isEmpty
                ? nil
                : truncateUTF8(app.bundleIdentifier, maxBytes: WindowDescriptor.maxBundleIDBytes)
            guard let identity = try? WindowIdentity(
                      windowID: window.windowID,
                      ownerPID: app.processID,
                      catalogRevision: catalogRevision
                  ),
                  let descriptor = try? WindowDescriptor(
                      identity: identity,
                      title: title,
                      applicationName: appName,
                      bundleID: bundleID,
                      availability: .visible
                  ),
                  let frame = try? SurfaceRect(
                      x: Double(window.frame.origin.x),
                      y: Double(window.frame.origin.y),
                      width: Double(window.frame.size.width),
                      height: Double(window.frame.size.height)
                  )
            else {
                return nil
            }
            let scale = scaleFactorForWindowFrame(window.frame)
            return AdvertisedWindowEntry(descriptor: descriptor, windowFrameGlobalPoints: frame, scaleFactor: scale)
        }

        private static func extractWindowGeometry(
            sampleBuffer: CMSampleBuffer,
            pixelBuffer: CVPixelBuffer,
            fallbackWindowFrame: CGRect
        ) -> CapturedWindowFrameGeometry? {
            let attachments = CMSampleBufferGetSampleAttachmentsArray(
                sampleBuffer,
                createIfNecessary: false
            ) as? [[SCStreamFrameInfo: Any]]
            return extractWindowGeometry(
                attachments: attachments?.first,
                pixelWidth: CVPixelBufferGetWidth(pixelBuffer),
                pixelHeight: CVPixelBufferGetHeight(pixelBuffer),
                fallbackWindowFrame: fallbackWindowFrame
            )
        }

        static func extractWindowGeometry(
            attachments info: [SCStreamFrameInfo: Any]?,
            pixelWidth: Int,
            pixelHeight: Int,
            fallbackWindowFrame: CGRect
        ) -> CapturedWindowFrameGeometry? {
            guard pixelWidth > 0, pixelHeight > 0,
                  let videoSize = try? ViewportPixels(width: UInt32(pixelWidth), height: UInt32(pixelHeight)),
                  let statusRaw = (info?[.status] as? NSNumber)?.intValue,
                  statusRaw == SCFrameStatus.complete.rawValue,
                  let contentRect = rectAttachment(info?[.contentRect]),
                  let scaleFactor = (info?[.scaleFactor] as? NSNumber)?.doubleValue,
                  scaleFactor.isFinite, scaleFactor > 0
            else {
                return nil
            }
            let screenRect = rectAttachment(info?[.screenRect]) ?? fallbackWindowFrame
            let originX = max(0, contentRect.origin.x * scaleFactor)
            let originY = max(0, contentRect.origin.y * scaleFactor)
            let maxWidth = max(0, Double(pixelWidth) - originX)
            let maxHeight = max(0, Double(pixelHeight) - originY)
            let videoContent = CGRect(
                x: originX,
                y: originY,
                width: min(maxWidth, contentRect.size.width * scaleFactor),
                height: min(maxHeight, contentRect.size.height * scaleFactor)
            )
            guard videoContent.width > 0, videoContent.height > 0,
                  let globalRect = try? SurfaceRect(
                      x: Double(screenRect.origin.x),
                      y: Double(screenRect.origin.y),
                      width: Double(screenRect.size.width),
                      height: Double(screenRect.size.height)
                  ),
                  let contentInWindow = try? SurfaceRect(
                      x: 0,
                      y: 0,
                      width: Double(screenRect.size.width),
                      height: Double(screenRect.size.height)
                  ),
                  let contentInVideo = try? SurfaceRect(
                      x: Double(videoContent.origin.x),
                      y: Double(videoContent.origin.y),
                      width: Double(videoContent.size.width),
                      height: Double(videoContent.size.height)
                  )
            else {
                return nil
            }
            return CapturedWindowFrameGeometry(
                windowFrameGlobalPoints: globalRect,
                contentInWindowPoints: contentInWindow,
                contentInVideoPixels: contentInVideo,
                videoSize: videoSize
            )
        }

        private static func rectAttachment(_ raw: Any?) -> CGRect? {
            guard let raw else {
                return nil
            }
            let cfObject = raw as CFTypeRef
            guard CFGetTypeID(cfObject) == CFDictionaryGetTypeID(),
                  let dictionary = raw as? NSDictionary
            else {
                return nil
            }
            var rect = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(dictionary as CFDictionary, &rect),
                  rect.width > 0,
                  rect.height > 0
            else {
                return nil
            }
            return rect
        }

        private static func scaleFactorForWindowFrame(_ frame: CGRect) -> UInt8 {
            var count: UInt32 = 0
            var displayID: CGDirectDisplayID = kCGNullDirectDisplay
            if CGGetDisplaysWithRect(frame, 1, &displayID, &count) == .success, count > 0 {
                return displayScaleFactor(for: displayID)
            }
            return 2
        }

        private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
            guard text.utf8.count > maxBytes else {
                return text
            }
            var result = ""
            var used = 0
            for scalar in text.unicodeScalars {
                let size = scalar.utf8.count
                guard used + size <= maxBytes else {
                    break
                }
                result.unicodeScalars.append(scalar)
                used += size
            }
            return result
        }
    }

    public final class DisplayReconfigurationObserver: @unchecked Sendable {
        private let onChange: @Sendable () -> Void
        private let isRegistered = Mutex(false)

        public init(onChange: @escaping @Sendable () -> Void) {
            self.onChange = onChange
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            if CGDisplayRegisterReconfigurationCallback(Self.callback, userInfo) == .success {
                isRegistered.withLock { $0 = true }
            }
        }

        deinit {
            let registered = isRegistered.withLock { state -> Bool in
                let was = state
                state = false
                return was
            }
            if registered {
                let userInfo = Unmanaged.passUnretained(self).toOpaque()
                CGDisplayRemoveReconfigurationCallback(Self.callback, userInfo)
            }
        }

        private static let callback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
            guard !flags.contains(.beginConfigurationFlag), let userInfo else {
                return
            }
            let observer = Unmanaged<DisplayReconfigurationObserver>.fromOpaque(userInfo).takeUnretainedValue()
            observer.onChange()
        }
    }
#endif
