#if os(macOS)
    import CoreProtocol
    import Foundation
    import InputEngine
    import RateControl
    import Synchronization

    private struct WindowStreamContext: Sendable {
        let epoch: UInt64
        let ownerID: UUID
        let streamID: UUID
        let initialToken: SurfaceToken
        let windowIdentity: WindowIdentity
        let inputEngine: InputEngine
    }

    struct WindowFrameEvent: Sendable {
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
            return try await windowSource.listWindows(catalogRevision: catalogRevision).filter { entry in
                !hiddenProcess.contains(entry.descriptor.identity.ownerPID)
            }
        }

        @discardableResult
        func updateSurfaceRevision(_ revision: UInt64, ownerID: UUID, streamID: UUID? = nil) async -> Bool {
            guard isCapturing,
                  activeOwnerID == ownerID,
                  revision > 0,
                  streamID == nil || activeStreamID == streamID
            else {
                return false
            }
            activeSurfaceRevision = revision
            latestFrame = nil
            pendingForceKeyframe = true
            await surfaceEndHandler?(ownerID, revision - 1)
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
                    usesRealPixels: request.isVirtual,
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
                if isStreamUserStopped(ownerID: request.ownerID, streamID: request.streamID) {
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
            let previous = await detachActiveResources(nextOwnerID: request.ownerID)
            if let previousStreamID = previous.streamID {
                await captureSource.stopCapture(streamID: previousStreamID)
            }
            await previous.encoder?.invalidate()
            guard captureEpoch == startedEpoch else {
                if isOwnerUserStopped(ownerID: request.ownerID) {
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
            ).showingCursor(showsCursor)
            let callbacks = launch.request.callbacks
            let context = launch.context
            let reportedReason = Mutex<DisplayStreamInactiveReason?>(nil)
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
                        reportedReason.withLock { $0 = reason }
                        Task { await self?.handleWindowInactive(context: context, reason: reason, callbacks: callbacks)
                        }
                    }
                )
            } catch {
                try await abortWindowStart(
                    context: context,
                    encoder: activeEncoder,
                    inputEngine: inputEngine,
                    reportedReason: reportedReason.withLock { $0 },
                    fallbackError: error
                )
            }
            if reportedReason.withLock({ $0 == .userStopped })
                || isStreamUserStopped(ownerID: context.ownerID, streamID: streamID) {
                try await abortWindowStart(
                    context: context,
                    encoder: activeEncoder,
                    inputEngine: inputEngine,
                    reportedReason: .userStopped,
                    fallbackError: .userStopped
                )
            }
            captureDidStart(streamID: streamID, configuration: config)
        }

        private func abortWindowStart(
            context: WindowStreamContext,
            encoder failedEncoder: any VideoFrameEncoder,
            inputEngine: InputEngine,
            reportedReason: DisplayStreamInactiveReason?,
            fallbackError: CaptureError
        ) async throws(CaptureError) -> Never {
            let resolved = resolveStartFailureError(
                epoch: context.epoch,
                ownerID: context.ownerID,
                streamID: context.streamID,
                reportedReason: reportedReason,
                fallbackError: fallbackError
            )
            await cleanupAfterStartFailure(epoch: context.epoch, streamID: context.streamID, encoder: failedEncoder)
            await inputEngine.invalidateSurface(
                sessionID: context.ownerID,
                token: context.initialToken,
                reason: .captureFailed
            )
            throw resolved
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
            guard isCapturing, captureEpoch == context.epoch, isNewestCapture(frame.timestampUs) else {
                return
            }
            var next: WindowFrameEvent? = frame
            while let current = next {
                next = nil
                await sendWindowFrame(current, context: context, onGeometryChanged: onGeometryChanged)
                if captureEpoch == context.epoch, !isUpdatingWindowGeometry {
                    next = heldWindowFrame
                    heldWindowFrame = nil
                }
            }
        }

        private func sendWindowFrame(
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
            guard let geometry = frame.geometry else {
                droppedFrameCount &+= 1
                return
            }
            guard !isUpdatingWindowGeometry else {
                droppedFrameCount &+= 1
                heldWindowFrame = frame
                return
            }
            heldWindowFrame = nil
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
            await storeAndSend(frame.buffer, timestampUs: frame.timestampUs, epoch: context.epoch)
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
                if reason == .userStopped {
                    await callbacks.onWindowInactiveWithReason?(context.ownerID, context.streamID, reason)
                }
                return
            }
            captureEpoch &+= 1
            lastInactiveReason = InactiveStreamRecord(
                ownerID: context.ownerID,
                streamID: context.streamID,
                reason: reason
            )
            let previous = await detachActiveResources()
            if reason == .userStopped {
                await callbacks.onWindowInactiveWithReason?(context.ownerID, context.streamID, reason)
            }
            await captureSource.stopCapture(streamID: context.streamID)
            await previous.encoder?.invalidate()
            guard reason != .userStopped else {
                return
            }
            if let onInactiveWithReason = callbacks.onWindowInactiveWithReason {
                await onInactiveWithReason(context.ownerID, context.streamID, reason)
            } else {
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
