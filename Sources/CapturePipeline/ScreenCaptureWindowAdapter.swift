#if os(macOS)
    import CoreGraphics
    import CoreMedia
    import CoreProtocol
    import CoreVideo
    import Foundation
    import ScreenCaptureKit
    import Synchronization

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
                onInactive: onInactive,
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
            let pixelWidth = CVPixelBufferGetWidth(pixelBuffer)
            let pixelHeight = CVPixelBufferGetHeight(pixelBuffer)
            guard pixelWidth > 0, pixelHeight > 0,
                  let videoSize = try? ViewportPixels(width: UInt32(pixelWidth), height: UInt32(pixelHeight))
            else {
                return nil
            }
            let attachments = CMSampleBufferGetSampleAttachmentsArray(
                sampleBuffer,
                createIfNecessary: false
            ) as? [[SCStreamFrameInfo: Any]]
            let info = attachments?.first
            let screenRect = rectAttachment(info?[.screenRect]) ?? fallbackWindowFrame
            let contentRect = rectAttachment(info?[.contentRect])
                ?? CGRect(x: 0, y: 0, width: Double(pixelWidth), height: Double(pixelHeight))
            let contentScale = (info?[.contentScale] as? NSNumber)?.doubleValue ?? 1.0
            let scaleFactor = (info?[.scaleFactor] as? NSNumber)?.doubleValue ?? 1.0
            let effectiveScale = max(1.0, scaleFactor * max(0.25, contentScale))
            let videoContent = CGRect(
                x: max(0, contentRect.origin.x * effectiveScale),
                y: max(0, contentRect.origin.y * effectiveScale),
                width: min(Double(pixelWidth), contentRect.size.width * effectiveScale),
                height: min(Double(pixelHeight), contentRect.size.height * effectiveScale)
            )
            guard let globalRect = try? SurfaceRect(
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
