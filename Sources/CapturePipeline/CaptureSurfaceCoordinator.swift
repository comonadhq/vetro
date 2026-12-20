#if os(macOS)
    import CoreProtocol
    import Foundation
    import InputEngine
    import RateControl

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

    private struct WindowStreamContext: Sendable {
        let epoch: UInt64
        let ownerID: UUID
        let streamID: UUID
        let initialToken: SurfaceToken
        let windowIdentity: WindowIdentity
        let inputEngine: InputEngine
    }

    private struct WindowFrameEvent: Sendable {
        let buffer: CapturedPixelBuffer
        let timestampUs: UInt64
        let geometry: CapturedWindowFrameGeometry?
    }

    private struct WindowStreamLaunch {
        let source: any WindowCaptureSource
        let request: WindowSurfaceStartRequest
        let context: WindowStreamContext
        let dimensions: (width: Int, height: Int)
    }

    public extension CaptureSessionCoordinator {
        func listWindows(catalogRevision: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
            guard let windowSource = captureSource as? any WindowCaptureSource else {
                return []
            }
            return try await windowSource.listWindows(catalogRevision: catalogRevision)
        }

        @discardableResult
        func updateSurfaceRevision(_ revision: UInt64, ownerID: UUID, streamID: UUID? = nil) -> Bool {
            guard isCapturing,
                  activeOwnerID == ownerID,
                  revision > 0,
                  streamID == nil || activeStreamID == streamID
            else {
                return false
            }
            activeSurfaceRevision = revision
            pendingForceKeyframe = true
            return true
        }

        func startDisplaySurface(
            _ request: DisplaySurfaceStartRequest,
            inputEngine: InputEngine,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> CaptureSurfaceReceipt {
            let token = try await beginSurfaceOrThrow(ownerID: request.ownerID, inputEngine: inputEngine)
            let streamID = request.streamID
            do throws(CaptureError) {
                let selected = try await start(
                    ownerID: request.ownerID,
                    streamID: streamID,
                    displayID: request.displayID,
                    codec: request.codec,
                    profile: request.profile,
                    surfaceRevision: token.revision,
                    onInactive: request.onDisplayInactive,
                    onEncodedPacket: onEncodedPacket
                )
                guard let bounds = request.boundsResolver(selected.id) else {
                    await stop(ownerID: request.ownerID, streamID: streamID)
                    await inputEngine.invalidateSurface(
                        sessionID: request.ownerID,
                        token: token,
                        reason: .captureFailed
                    )
                    throw .displayNotFound(selected.id)
                }
                let committed = await inputEngine.commitSurface(
                    .display(surface: token, id: selected.id, bounds: bounds),
                    token: token
                )
                guard committed else {
                    await stop(ownerID: request.ownerID, streamID: streamID)
                    throw .encoderInvalidated
                }
                let info = try makeDisplaySurfaceInfo(selected, isVirtual: request.isVirtual, aspect: request.aspect)
                return CaptureSurfaceReceipt(surface: .display(info), token: token, streamID: streamID)
            } catch {
                await inputEngine.invalidateSurface(sessionID: request.ownerID, token: token, reason: .captureFailed)
                throw error
            }
        }

        func startWindowSurface(
            _ request: WindowSurfaceStartRequest,
            inputEngine: InputEngine,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> CaptureSurfaceReceipt {
            guard let windowSource = captureSource as? any WindowCaptureSource else {
                throw .windowNotFound(request.entry.descriptor.identity.windowID)
            }
            let token = try await beginSurfaceOrThrow(ownerID: request.ownerID, inputEngine: inputEngine)
            let startedEpoch = try await prepareWindowPipeline(
                request,
                token: token,
                onEncodedPacket: onEncodedPacket
            )
            let dimensions = Self.windowEncoderDimensions(for: request.entry)
            isCapturing = true
            try await launchWindowStream(
                WindowStreamLaunch(
                    source: windowSource,
                    request: request,
                    context: WindowStreamContext(
                        epoch: startedEpoch,
                        ownerID: request.ownerID,
                        streamID: request.streamID,
                        initialToken: token,
                        windowIdentity: request.entry.descriptor.identity,
                        inputEngine: inputEngine
                    ),
                    dimensions: dimensions
                ),
                inputEngine: inputEngine
            )
            guard captureEpoch == startedEpoch else {
                if let last = lastInactiveReason,
                   last.ownerID == request.ownerID,
                   last.reason == .userStopped {
                    throw .userStopped
                }
                throw .encoderInvalidated
            }
            let info = try makeWindowSurfaceInfo(request.entry, dimensions: dimensions)
            return CaptureSurfaceReceipt(surface: .window(info), token: token, streamID: request.streamID)
        }

        private func prepareWindowPipeline(
            _ request: WindowSurfaceStartRequest,
            token: SurfaceToken,
            onEncodedPacket: @escaping PacketHandler
        ) async throws(CaptureError) -> UInt64 {
            captureEpoch &+= 1
            let startedEpoch = captureEpoch
            let streamID = request.streamID
            lastInactiveReason = nil
            let previous = detachActiveResources()
            activeOwnerID = request.ownerID
            if let previousStreamID = previous.streamID {
                await captureSource.stopCapture(streamID: previousStreamID)
            }
            await previous.encoder?.invalidate()
            guard captureEpoch == startedEpoch else {
                if let last = lastInactiveReason,
                   last.ownerID == request.ownerID,
                   last.reason == .userStopped {
                    throw .userStopped
                }
                throw .encoderInvalidated
            }
            let controller = AdaptiveRateController(profile: request.profile)
            let dimensions = Self.windowEncoderDimensions(for: request.entry)
            let config = try VideoEncoderConfiguration(
                codec: request.codec,
                width: dimensions.width,
                height: dimensions.height,
                targetBitrateBps: controller.currentBitrateBps,
                targetFPS: controller.currentFPS
            )
            let newEncoder = try encoderFactory(config)
            installActivePipeline(ActivePipelineSetup(
                ownerID: request.ownerID,
                streamID: streamID,
                encoder: newEncoder,
                controller: controller,
                codec: request.codec,
                profile: request.profile,
                surfaceRevision: token.revision,
                display: nil,
                windowIdentity: request.entry.descriptor.identity,
                handler: onEncodedPacket
            ))
            return startedEpoch
        }

        private func launchWindowStream(
            _ launch: WindowStreamLaunch,
            inputEngine: InputEngine
        ) async throws(CaptureError) {
            guard let streamID = activeStreamID,
                  let activeEncoder = encoder,
                  let controller = rateController
            else {
                throw .encoderInvalidated
            }
            let config = try VideoEncoderConfiguration(
                codec: launch.request.codec,
                width: launch.dimensions.width,
                height: launch.dimensions.height,
                targetBitrateBps: controller.currentBitrateBps,
                targetFPS: controller.currentFPS
            )
            let callbacks = launch.request.callbacks
            let context = launch.context
            do throws(CaptureError) {
                try await launch.source.startWindowCapture(
                    streamID: streamID,
                    identity: launch.request.entry.descriptor.identity,
                    configuration: config,
                    onFrame: { [weak self] buffer, timestampUs, geometry in
                        let event = WindowFrameEvent(buffer: buffer, timestampUs: timestampUs, geometry: geometry)
                        Task {
                            await self?.handleCapturedWindowFrame(
                                event,
                                context: context,
                                onGeometryChanged: callbacks.onWindowGeometryChanged
                            )
                        }
                    },
                    onInactiveWithReason: { [weak self] reason in
                        Task {
                            await self?.handleWindowInactive(
                                context: context,
                                reason: reason,
                                callbacks: callbacks
                            )
                        }
                    }
                )
            } catch {
                await cleanupAfterStartFailure(epoch: context.epoch, streamID: streamID, encoder: activeEncoder)
                await inputEngine.invalidateSurface(
                    sessionID: context.ownerID,
                    token: context.initialToken,
                    reason: .captureFailed
                )
                throw error
            }
        }

        private func beginSurfaceOrThrow(
            ownerID: UUID,
            inputEngine: InputEngine
        ) async throws(CaptureError) -> SurfaceToken {
            do {
                return try await inputEngine.beginSurfaceChange(sessionID: ownerID, reason: .selection)
            } catch InputEngineError.surfaceRevisionExhausted {
                throw .surfaceRevisionExhausted
            } catch {
                throw .encoderInvalidated
            }
        }

        private func handleCapturedWindowFrame(
            _ frame: WindowFrameEvent,
            context: WindowStreamContext,
            onGeometryChanged: @escaping @Sendable (UUID, UUID, CapturedWindowFrameGeometry) async -> Void
        ) async {
            guard isCapturing,
                  captureEpoch == context.epoch,
                  activeOwnerID == context.ownerID,
                  activeStreamID == context.streamID
            else {
                return
            }
            guard !isUpdatingWindowGeometry, let geometry = frame.geometry else {
                droppedFrameCount &+= 1
                return
            }
            if lastWindowGeometry == nil {
                guard await commitInitialWindowGeometry(geometry, context: context) else {
                    droppedFrameCount &+= 1
                    return
                }
            } else if geometry != lastWindowGeometry {
                let previousRevision = activeSurfaceRevision
                isUpdatingWindowGeometry = true
                defer {
                    if captureEpoch == context.epoch {
                        isUpdatingWindowGeometry = false
                    }
                }
                await onGeometryChanged(context.ownerID, context.streamID, geometry)
                guard isCapturing,
                      captureEpoch == context.epoch,
                      activeOwnerID == context.ownerID,
                      activeStreamID == context.streamID,
                      activeSurfaceRevision > previousRevision
                else {
                    droppedFrameCount &+= 1
                    return
                }
                lastWindowGeometry = geometry
            }
            await handleCapturedFrame(frame.buffer, timestampUs: frame.timestampUs, epoch: context.epoch)
        }

        private func commitInitialWindowGeometry(
            _ geometry: CapturedWindowFrameGeometry,
            context: WindowStreamContext
        ) async -> Bool {
            guard let initial = try? geometry.makeInputGeometry(
                identity: context.windowIdentity,
                surface: context.initialToken
            ) else {
                return false
            }
            isUpdatingWindowGeometry = true
            defer {
                if captureEpoch == context.epoch {
                    isUpdatingWindowGeometry = false
                }
            }
            let committed = await context.inputEngine.commitSurface(.window(initial), token: context.initialToken)
            guard committed,
                  isCapturing,
                  captureEpoch == context.epoch,
                  activeOwnerID == context.ownerID,
                  activeStreamID == context.streamID
            else {
                return false
            }
            lastWindowGeometry = geometry
            return true
        }

        private func handleWindowInactive(
            context: WindowStreamContext,
            reason: DisplayStreamInactiveReason,
            callbacks: WindowSurfaceCallbacks
        ) async {
            guard isCapturing,
                  captureEpoch == context.epoch,
                  activeOwnerID == context.ownerID,
                  activeStreamID == context.streamID
            else {
                return
            }
            if reason == .userStopped {
                captureEpoch &+= 1
                let previous = detachActiveResources()
                lastInactiveReason = (ownerID: context.ownerID, reason: .userStopped)
                await captureSource.stopCapture(streamID: context.streamID)
                await previous.encoder?.invalidate()
            }
            if let onInactiveWithReason = callbacks.onWindowInactiveWithReason {
                await onInactiveWithReason(context.ownerID, context.streamID, reason)
            } else if reason != .userStopped {
                await callbacks.onWindowInactive(context.ownerID, context.streamID)
            }
        }

        private func makeDisplaySurfaceInfo(
            _ display: DisplayDescriptor,
            isVirtual: Bool,
            aspect: DisplayAspect?
        ) throws(CaptureError) -> DisplaySurfaceInfo {
            do {
                return try DisplaySurfaceInfo(
                    displayID: display.id,
                    isVirtual: isVirtual,
                    aspect: aspect,
                    width: max(1, display.width),
                    height: max(1, display.height),
                    scaleFactor: max(1, display.scaleFactor)
                )
            } catch {
                throw .protocolViolation(error)
            }
        }

        private func makeWindowSurfaceInfo(
            _ entry: AdvertisedWindowEntry,
            dimensions: (width: Int, height: Int)
        ) throws(CaptureError) -> WindowSurfaceInfo {
            do {
                return try WindowSurfaceInfo(
                    identity: entry.descriptor.identity,
                    title: entry.descriptor.title,
                    applicationName: entry.descriptor.applicationName,
                    width: UInt16(clamping: dimensions.width),
                    height: UInt16(clamping: dimensions.height),
                    scaleFactor: max(1, entry.scaleFactor)
                )
            } catch {
                throw .protocolViolation(error)
            }
        }

        private static func windowEncoderDimensions(for entry: AdvertisedWindowEntry) -> (width: Int, height: Int) {
            let scale = Double(max(1, min(2, entry.scaleFactor)))
            let rawWidth = Int(entry.windowFrameGlobalPoints.width * scale)
            let rawHeight = Int(entry.windowFrameGlobalPoints.height * scale)
            let clampedWidth = max(64, min(3840, rawWidth))
            let clampedHeight = max(64, min(2160, rawHeight))
            return ((clampedWidth / 2) * 2, (clampedHeight / 2) * 2)
        }
    }
#endif
