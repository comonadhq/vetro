import CapturePipeline
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import RateControl
import VirtualDisplayRuntime

extension HostSessionController {
    func beginSurfaceOperation() -> UInt64 {
        surfaceState.surfaceOperationEpoch &+= 1
        surfaceState.activeWindowStreamID = nil
        return surfaceState.surfaceOperationEpoch
    }

    func isSurfaceOperationCurrent(_ opEpoch: UInt64, sessionID: UUID) -> Bool {
        activeSessionID == sessionID && surfaceState.surfaceOperationEpoch == opEpoch
    }

    func makeOpenWelcomeGate() -> WelcomeFrameGate {
        let gate = WelcomeFrameGate()
        _ = gate.markWelcomeSent()
        return gate
    }

    func applyLocalSurfaceOutcome(_ outcome: SurfaceOutcome) {
        surfaceState.activeOutcome = outcome
        isCaptureActive = outcome.surfaceRevision > 0
        switch outcome.surface {
        case let .display(info):
            surfaceState.activeVirtualAspect = info.isVirtual ? info.aspect : nil
            surfaceState.surfaceStatusSummary = info.isVirtual
                ? "Vetro Display (\(info.width)x\(info.height))"
                : "Display \(info.displayID)"
        case let .window(info):
            surfaceState.surfaceStatusSummary = "Focus: \(info.applicationName)"
        case let .unavailable(reason):
            surfaceState.surfaceStatusSummary = "Surface unavailable (\(reason.rawValue))"
        }
    }

    func disableVirtualDisplay(
        requestID: UUID,
        opEpoch: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(ownerID: sessionID)
        surfaceState.activeVirtualAspect = nil
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
            return
        }
        await pushLatestDisplays(sessionID: sessionID, on: host)
        let fallback = DisplayFallbackRequest(
            requestID: requestID,
            opEpoch: opEpoch,
            reason: .noDisplays,
            rejection: nil,
            sessionID: sessionID
        )
        await fallbackToAvailableDisplay(fallback, on: host)
    }

    func applyVirtualDisplayResolution(
        _ resolution: VirtualDisplayResolution,
        context: VirtualDisplayApplyContext,
        on host: HostSessionArbiter
    ) async {
        let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
        switch resolution {
        case let .virtualDisplay(displayID, _):
            let options = DisplayActivationOptions(
                displayID: displayID,
                isVirtual: true,
                aspect: context.request.aspect,
                codec: surfaceState.activeCodec,
                welcomeGate: gate
            )
            let result = await activateDisplaySurface(options, sessionID: context.sessionID)
            guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
            switch result {
            case let .success(receipt):
                await pushLatestDisplays(sessionID: context.sessionID, on: host)
                guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
                if let outcome = try? SurfaceOutcome(
                    requestID: context.requestID,
                    surfaceRevision: receipt.token.revision,
                    surface: receipt.surface
                ) {
                    await publishSurfaceOutcome(outcome, sessionID: context.sessionID, on: host)
                }
            case let .failure(error):
                await handleVirtualDisplayCaptureFailure(error, context: context, on: host)
            }
        case let .unchanged(displayID, _, _):
            await handleVirtualDisplayApplyRejected(displayID: displayID, context: context, gate: gate, on: host)
        case .physicalDisplayRequired:
            let fallback = DisplayFallbackRequest(
                requestID: context.requestID,
                opEpoch: context.opEpoch,
                reason: .noDisplays,
                rejection: .virtualDisplayUnavailable,
                sessionID: context.sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
        }
    }

    private func handleVirtualDisplayCaptureFailure(
        _ error: CaptureError,
        context: VirtualDisplayApplyContext,
        on host: HostSessionArbiter
    ) async {
        if !context.hadVirtualBefore {
            surfaceState.lastReleaseReceipt = await virtualDisplayManager.release(ownerID: context.sessionID)
            guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
            let fallback = DisplayFallbackRequest(
                requestID: context.requestID,
                opEpoch: context.opEpoch,
                reason: .captureFailed,
                rejection: .captureFailed,
                sessionID: context.sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
        } else {
            let unavailable = unavailableOutcome(
                for: error,
                requestID: context.requestID,
                rejection: .captureFailed
            )
            await publishSurfaceOutcome(unavailable, sessionID: context.sessionID, on: host)
        }
    }

    private func handleVirtualDisplayApplyRejected(
        displayID: UInt32,
        context: VirtualDisplayApplyContext,
        gate: WelcomeFrameGate,
        on host: HostSessionArbiter
    ) async {
        let priorAspect = surfaceState.activeVirtualAspect ?? .viewport
        let options = DisplayActivationOptions(
            displayID: displayID,
            isVirtual: true,
            aspect: priorAspect,
            codec: surfaceState.activeCodec,
            welcomeGate: gate
        )
        let result = await activateDisplaySurface(options, sessionID: context.sessionID)
        guard isSurfaceOperationCurrent(context.opEpoch, sessionID: context.sessionID) else { return }
        switch result {
        case let .success(receipt):
            if let outcome = try? SurfaceOutcome(
                requestID: context.requestID,
                surfaceRevision: receipt.token.revision,
                surface: receipt.surface,
                rejection: .modeApplyRejected
            ) {
                await publishSurfaceOutcome(outcome, sessionID: context.sessionID, on: host)
            }
        case let .failure(error):
            let unavailable = unavailableOutcome(
                for: error,
                requestID: context.requestID,
                rejection: .modeApplyRejected
            )
            await publishSurfaceOutcome(unavailable, sessionID: context.sessionID, on: host)
        }
    }

    func startVerifiedWindowSurface(
        _ entry: AdvertisedWindowEntry,
        requestID: UUID,
        opEpoch: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let arbiter = sessionArbiter else { return }
        let streamID = UUID()
        surfaceState.activeWindowStreamID = streamID
        let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
        let callbacks = WindowSurfaceCallbacks(
            onWindowInactive: { [weak self] ownerID, callbackStreamID in
                await self?.handleWindowInactiveEvent(ownerID: ownerID, streamID: callbackStreamID, on: host)
            },
            onWindowGeometryChanged: { [weak self] ownerID, callbackStreamID, geometry in
                await self?.handleWindowGeometryEvent(
                    ownerID: ownerID,
                    streamID: callbackStreamID,
                    geometry: geometry,
                    entry: entry,
                    on: host
                )
            }
        )
        let request = WindowSurfaceStartRequest(
            ownerID: sessionID,
            streamID: streamID,
            entry: entry,
            codec: surfaceState.activeCodec,
            profile: activeCaptureProfile,
            callbacks: callbacks
        )
        do {
            let receipt = try await captureCoordinator.startWindowSurface(request, inputEngine: inputEngine) { packet in
                guard gate.shouldForwardPacket(isKeyframe: packet.isKeyframe),
                      let encoded = try? packet.encode(),
                      let frame = try? WireFrame(channel: .video, payload: encoded)
                else { return }
                try? await arbiter.sendFrame(frame, forSession: sessionID)
            }
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
                await cleanupSupersededSurface(
                    sessionID: sessionID,
                    streamID: receipt.streamID,
                    token: receipt.token
                )
                return
            }
            if let outcome = try? SurfaceOutcome(
                requestID: requestID,
                surfaceRevision: receipt.token.revision,
                surface: receipt.surface
            ) {
                await publishSurfaceOutcome(outcome, sessionID: sessionID, on: host)
            }
        } catch {
            if surfaceState.activeWindowStreamID == streamID {
                surfaceState.activeWindowStreamID = nil
            }
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return }
            let unavailable = unavailableOutcome(for: error, requestID: requestID, rejection: .windowUnavailable)
            await publishSurfaceOutcome(unavailable, sessionID: sessionID, on: host)
        }
    }

    func handleWindowInactiveEvent(ownerID: UUID, streamID: UUID, on host: HostSessionArbiter) async {
        guard activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
        let opEpoch = beginSurfaceOperation()
        let fallback = DisplayFallbackRequest(
            requestID: nil,
            opEpoch: opEpoch,
            reason: .windowClosed,
            rejection: nil,
            sessionID: ownerID
        )
        await fallbackToAvailableDisplay(fallback, on: host)
    }

    func handleWindowGeometryEvent(
        ownerID: UUID,
        streamID: UUID,
        geometry: CapturedWindowFrameGeometry,
        entry: AdvertisedWindowEntry,
        on host: HostSessionArbiter
    ) async {
        guard activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
        do {
            let nextToken = try await inputEngine.beginSurfaceChange(sessionID: ownerID, reason: .geometryChanged)
            guard activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
            let updatedGeometry = try geometry.makeInputGeometry(
                identity: entry.descriptor.identity,
                surface: nextToken
            )
            guard await inputEngine.commitSurface(.window(updatedGeometry), token: nextToken),
                  activeSessionID == ownerID,
                  surfaceState.activeWindowStreamID == streamID
            else { return }
            await captureCoordinator.updateSurfaceRevision(
                nextToken.revision,
                ownerID: ownerID,
                streamID: streamID
            )
            let info = try WindowSurfaceInfo(
                identity: entry.descriptor.identity,
                title: entry.descriptor.title,
                applicationName: entry.descriptor.applicationName,
                width: UInt16(clamping: geometry.videoSize.width),
                height: UInt16(clamping: geometry.videoSize.height),
                scaleFactor: max(1, entry.scaleFactor)
            )
            let outcome = try SurfaceOutcome(
                requestID: nil,
                surfaceRevision: nextToken.revision,
                surface: .window(info)
            )
            await publishSurfaceOutcome(outcome, sessionID: ownerID, on: host)
        } catch {
            guard activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
            let opEpoch = beginSurfaceOperation()
            let fallback = DisplayFallbackRequest(
                requestID: nil,
                opEpoch: opEpoch,
                reason: .windowClosed,
                rejection: nil,
                sessionID: ownerID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
        }
    }

    func fallbackToAvailableDisplay(_ request: DisplayFallbackRequest, on host: HostSessionArbiter) async {
        let virtualID = await virtualDisplayManager.activeVirtualDisplayID(for: request.sessionID)
        let preferredID: UInt32? = if let virtualID {
            virtualID
        } else {
            await listAdvertisedDisplays(for: request.sessionID)?.first?.id
        }
        let aspect = virtualID != nil
            ? await virtualDisplayManager.activeVirtualDisplayAspect(for: request.sessionID)
            : nil
        guard isSurfaceOperationCurrent(request.opEpoch, sessionID: request.sessionID) else { return }
        let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
        let options = DisplayActivationOptions(
            displayID: preferredID,
            isVirtual: virtualID != nil,
            aspect: aspect,
            codec: surfaceState.activeCodec,
            welcomeGate: gate
        )
        let result = await activateDisplaySurface(options, sessionID: request.sessionID)
        guard isSurfaceOperationCurrent(request.opEpoch, sessionID: request.sessionID) else { return }
        switch result {
        case let .success(receipt):
            if let outcome = try? SurfaceOutcome(
                requestID: request.requestID,
                surfaceRevision: receipt.token.revision,
                surface: receipt.surface,
                rejection: request.rejection
            ) {
                await publishSurfaceOutcome(outcome, sessionID: request.sessionID, on: host)
            }
        case let .failure(error):
            let finalReason: SurfaceUnavailableReason = error == .screenRecordingPermissionDenied
                ? .screenRecordingDenied
                : request.reason
            let unavailable = SurfaceOutcome.unavailable(
                finalReason,
                requestID: request.requestID,
                rejection: request.rejection
            )
            await publishSurfaceOutcome(unavailable, sessionID: request.sessionID, on: host)
        }
    }

    func rejectPreservingCurrentSurface(
        requestID: UUID,
        rejection: SurfaceRejectionReason,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        let base = surfaceState.activeOutcome ?? SurfaceOutcome.unavailable(
            .noDisplays,
            requestID: requestID,
            rejection: rejection
        )
        if let outcome = try? SurfaceOutcome(
            requestID: requestID,
            surfaceRevision: base.surfaceRevision,
            surface: base.surface,
            rejection: rejection
        ) {
            await sendControl(.surfaceChanged(outcome), sessionID: sessionID, on: host)
        }
    }

    func activateDisplaySurface(
        _ options: DisplayActivationOptions,
        sessionID: UUID
    ) async -> Result<CaptureSurfaceReceipt, CaptureError> {
        guard activeSessionID == sessionID, let arbiter = sessionArbiter else {
            return .failure(.encoderInvalidated)
        }
        let request = DisplaySurfaceStartRequest(
            ownerID: sessionID,
            displayID: options.displayID,
            isVirtual: options.isVirtual,
            aspect: options.aspect,
            codec: options.codec,
            profile: activeCaptureProfile,
            boundsResolver: displayBoundsResolver
        )
        do {
            let receipt = try await captureCoordinator
                .startDisplaySurface(request, inputEngine: inputEngine) { packet in
                    guard options.welcomeGate.shouldForwardPacket(isKeyframe: packet.isKeyframe),
                          let encoded = try? packet.encode(),
                          let frame = try? WireFrame(channel: .video, payload: encoded)
                    else { return }
                    try? await arbiter.sendFrame(frame, forSession: sessionID)
                }
            guard activeSessionID == sessionID, isSharingBadgeVisible else {
                await cleanupSupersededSurface(
                    sessionID: sessionID,
                    streamID: receipt.streamID,
                    token: receipt.token
                )
                return .failure(.encoderInvalidated)
            }
            return .success(receipt)
        } catch CaptureError.screenRecordingPermissionDenied {
            if activeSessionID == sessionID {
                screenRecordingBannerMessage = "Screen Recording permission is required to stream macOS displays."
            }
            return .failure(.screenRecordingPermissionDenied)
        } catch let error where options.codec == .hevc && isEncoderSetupFailure(error) {
            surfaceState.activeCodec = .h264
            let fallbackOptions = DisplayActivationOptions(
                displayID: options.displayID,
                isVirtual: options.isVirtual,
                aspect: options.aspect,
                codec: .h264,
                welcomeGate: options.welcomeGate
            )
            return await activateDisplaySurface(fallbackOptions, sessionID: sessionID)
        } catch {
            if activeSessionID == sessionID {
                lastErrorMessage = "\(error)"
            }
            return .failure(error)
        }
    }

    func cleanupSupersededSurface(sessionID: UUID, streamID: UUID, token: SurfaceToken) async {
        if surfaceState.activeWindowStreamID == streamID {
            surfaceState.activeWindowStreamID = nil
        }
        await captureCoordinator.stop(ownerID: sessionID, streamID: streamID)
        await inputEngine.invalidateSurface(sessionID: sessionID, token: token, reason: .captureFailed)
    }

    func isEncoderSetupFailure(_ error: CaptureError) -> Bool {
        if case .encoderSetupFailed = error {
            return true
        }
        return false
    }

    func handleSystemDisplaysReconfigured() async {
        guard isHosting, let sessionID = activeSessionID, let arbiter = sessionArbiter,
              let displays = await listAdvertisedDisplays(for: sessionID),
              activeSessionID == sessionID
        else { return }
        await sendControl(.displaysUpdated(displays), sessionID: sessionID, on: arbiter)
        guard case let .display(activeInfo) = surfaceState.activeOutcome?.surface,
              !displays.contains(where: { $0.id == activeInfo.displayID })
        else { return }
        let opEpoch = beginSurfaceOperation()
        await captureCoordinator.stop(ownerID: sessionID)
        await inputEngine.invalidateSurface(sessionID: sessionID, reason: .captureFailed)
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else { return }
        let fallback = DisplayFallbackRequest(
            requestID: nil,
            opEpoch: opEpoch,
            reason: .noDisplays,
            rejection: nil,
            sessionID: sessionID
        )
        await fallbackToAvailableDisplay(fallback, on: arbiter)
    }

    func pushLatestDisplays(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let displays = await listAdvertisedDisplays(for: sessionID),
              activeSessionID == sessionID
        else { return }
        await sendControl(.displaysUpdated(displays), sessionID: sessionID, on: host)
    }

    func listAdvertisedDisplays(for sessionID: UUID) async -> [DisplayDescriptor]? {
        guard let displays = try? await captureCoordinator.listDisplays() else {
            return nil
        }
        let ownedVirtualID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID)
        return displays.filter { display in
            display.id == ownedVirtualID
                || CGDisplayVendorNumber(display.id) != CoreGraphicsVirtualDisplayDriver.vendorID
        }
    }

    func unavailableOutcome(
        for error: CaptureError,
        requestID: UUID?,
        rejection: SurfaceRejectionReason?
    ) -> SurfaceOutcome {
        let reason: SurfaceUnavailableReason = switch error {
        case .noDisplaysAvailable, .displayNotFound:
            .noDisplays
        case .screenRecordingPermissionDenied:
            .screenRecordingDenied
        case .surfaceRevisionExhausted:
            .revisionExhausted
        case .windowNotFound, .staleWindowCatalog:
            .windowClosed
        default:
            .captureFailed
        }
        return SurfaceOutcome.unavailable(reason, requestID: requestID, rejection: rejection)
    }
}
