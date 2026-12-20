import CapturePipeline
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import RateControl
import VirtualDisplayRuntime

struct WindowSurfaceActivation {
    let entry: AdvertisedWindowEntry
    let requestID: UUID?
    let opEpoch: UInt64
    let sessionID: UUID
    var rejection: SurfaceRejectionReason?
}

extension HostSessionController {
    func beginSurfaceOperation(clearsWindowStream: Bool = true) -> UInt64 {
        surfaceState.surfaceOperationEpoch &+= 1
        if clearsWindowStream {
            surfaceState.activeWindowStreamID = nil
        }
        return surfaceState.surfaceOperationEpoch
    }

    func isSurfaceOperationCurrent(_ opEpoch: UInt64, sessionID: UUID) -> Bool {
        isHosting && activeSessionID == sessionID && surfaceState.surfaceOperationEpoch == opEpoch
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
            surfaceState.activeWindowEntry = nil
            surfaceState.activeVirtualAspect = info.isVirtual ? info.aspect : nil
            surfaceState.surfaceStatusSummary = info.isVirtual
                ? "Vetro Display (\(info.width)x\(info.height))"
                : "Display \(info.displayID)"
        case let .window(info):
            surfaceState.surfaceStatusSummary = "Focus: \(info.applicationName)"
        case let .unavailable(reason):
            surfaceState.activeWindowEntry = nil
            surfaceState.surfaceStatusSummary = "Surface unavailable (\(reason.rawValue))"
        }
    }

    func startVerifiedWindowSurface(
        _ activation: WindowSurfaceActivation,
        on host: HostSessionArbiter
    ) async {
        guard isSurfaceOperationCurrent(activation.opEpoch, sessionID: activation.sessionID),
              let arbiter = sessionArbiter
        else { return }
        let entry = activation.entry
        let sessionID = activation.sessionID
        let streamID = UUID()
        surfaceState.activeDisplayStreamID = nil
        surfaceState.activeWindowStreamID = streamID
        let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
        let request = makeWindowSurfaceStartRequest(entry: entry, sessionID: sessionID, streamID: streamID, on: host)
        await withPendingSurfaceActivation(sessionID: sessionID, on: host) {
            do throws(CaptureError) {
                let receipt = try await captureCoordinator.startWindowSurface(
                    request,
                    inputEngine: inputEngine
                ) { packet in
                    guard gate.shouldForwardPacket(isKeyframe: packet.isKeyframe),
                          let encoded = try? packet.encode(),
                          let frame = try? WireFrame(channel: .video, payload: encoded)
                    else { return }
                    try? await arbiter.sendFrame(frame, forSession: sessionID)
                }
                guard isSurfaceOperationCurrent(activation.opEpoch, sessionID: sessionID),
                      surfaceState.activeWindowStreamID == receipt.streamID
                else {
                    await cleanupSupersededSurface(
                        sessionID: sessionID,
                        streamID: receipt.streamID,
                        token: receipt.token
                    )
                    return
                }
                surfaceState.activeWindowEntry = entry
                if let outcome = try? SurfaceOutcome(
                    requestID: activation.requestID,
                    surfaceRevision: receipt.token.revision,
                    surface: receipt.surface,
                    rejection: activation.rejection
                ) {
                    await publishSurfaceOutcome(outcome, sessionID: sessionID, on: host)
                }
            } catch {
                await handleWindowSurfaceStartFailure(error, activation: activation, streamID: streamID, on: host)
            }
        }
    }

    private func handleWindowSurfaceStartFailure(
        _ error: CaptureError,
        activation: WindowSurfaceActivation,
        streamID: UUID,
        on host: HostSessionArbiter
    ) async {
        let streamAlreadyCleared = surfaceState.activeWindowStreamID != streamID
        if surfaceState.activeWindowStreamID == streamID {
            surfaceState.activeWindowStreamID = nil
        }
        guard isSurfaceOperationCurrent(activation.opEpoch, sessionID: activation.sessionID) else { return }
        if error == .userStopped || surfaceState.isCaptureSuppressedByUserStop {
            isCaptureActive = false
            surfaceState.isCaptureSuppressedByUserStop = true
            return
        }
        if activation.requestID == nil,
           error == .encoderInvalidated,
           streamAlreadyCleared || power.powerControlPort.isScreenLocked() || surfaceState.hasDeferredUnlockRecovery {
            isCaptureActive = false
            return
        }
        if activation.rejection == .viewOnlyBlocked || activation.requestID == nil {
            let fallback = DisplayFallbackRequest(
                requestID: activation.requestID,
                opEpoch: activation.opEpoch,
                reason: .windowClosed,
                rejection: activation.rejection,
                sessionID: activation.sessionID
            )
            await fallbackToAvailableDisplay(fallback, on: host)
            return
        }
        let unavailable = unavailableOutcome(
            for: error,
            requestID: activation.requestID,
            rejection: activation.rejection ?? .windowUnavailable
        )
        await publishSurfaceOutcome(unavailable, sessionID: activation.sessionID, on: host)
    }

    func handleWindowInactiveEvent(
        ownerID: UUID,
        streamID: UUID,
        reason: DisplayStreamInactiveReason = .systemInactive,
        on host: HostSessionArbiter
    ) async {
        guard isHosting, activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
        if reason == .userStopped {
            surfaceState.activeWindowStreamID = nil
            isCaptureActive = false
            surfaceState.isCaptureSuppressedByUserStop = true
            await captureCoordinator.stop(ownerID: ownerID, streamID: streamID)
            return
        }
        if power.powerControlPort.isScreenLocked()
            || surfaceState.isUnlockCaptureRestartInFlight
            || surfaceState.hasDeferredUnlockRecovery {
            surfaceState.activeWindowStreamID = nil
            isCaptureActive = false
            if !power.powerControlPort.isScreenLocked(), !surfaceState.isCaptureSuppressedByUserStop {
                surfaceState.hasDeferredUnlockRecovery = true
            }
            await captureCoordinator.stop(ownerID: ownerID, streamID: streamID)
            return
        }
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
        guard isHosting, activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
        do {
            let nextToken = try await inputEngine.beginSurfaceChange(sessionID: ownerID, reason: .geometryChanged)
            guard isHosting, activeSessionID == ownerID, surfaceState.activeWindowStreamID == streamID else { return }
            let updatedGeometry = try geometry.makeInputGeometry(
                identity: entry.descriptor.identity,
                surface: nextToken
            )
            guard await inputEngine.commitSurface(.window(updatedGeometry), token: nextToken),
                  isHosting,
                  activeSessionID == ownerID,
                  surfaceState.activeWindowStreamID == streamID
            else { return }
            guard await captureCoordinator.updateSurfaceRevision(
                      nextToken.revision,
                      ownerID: ownerID,
                      streamID: streamID
                  ),
                  isHosting,
                  activeSessionID == ownerID,
                  surfaceState.activeWindowStreamID == streamID
            else {
                await inputEngine.invalidateSurface(sessionID: ownerID, token: nextToken, reason: .captureFailed)
                return
            }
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
        await withPendingSurfaceActivation(sessionID: request.sessionID, on: host) {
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
        guard isHosting, activeSessionID == sessionID, let arbiter = sessionArbiter else {
            return .failure(.encoderInvalidated)
        }
        let streamID = UUID()
        surfaceState.activeDisplayStreamID = streamID
        let request = DisplaySurfaceStartRequest(
            ownerID: sessionID,
            streamID: streamID,
            displayID: options.displayID,
            isVirtual: options.isVirtual,
            aspect: options.aspect,
            codec: options.codec,
            profile: activeCaptureProfile,
            boundsResolver: displayBoundsResolver,
            onDisplayInactive: { [weak self] ownerID, callbackStreamID, reason in
                await self?.handleDisplayInactiveEvent(
                    ownerID: ownerID,
                    streamID: callbackStreamID,
                    reason: reason
                )
            }
        )
        return await withPendingSurfaceActivation(sessionID: sessionID) {
            do throws(CaptureError) {
                let receipt = try await captureCoordinator
                    .startDisplaySurface(request, inputEngine: inputEngine) { packet in
                        guard options.welcomeGate.shouldForwardPacket(isKeyframe: packet.isKeyframe),
                              let encoded = try? packet.encode(),
                              let frame = try? WireFrame(channel: .video, payload: encoded)
                        else { return }
                        try? await arbiter.sendFrame(frame, forSession: sessionID)
                    }
                guard isHosting,
                      activeSessionID == sessionID,
                      isSharingBadgeVisible,
                      surfaceState.activeDisplayStreamID == receipt.streamID
                else {
                    await cleanupSupersededSurface(
                        sessionID: sessionID,
                        streamID: receipt.streamID,
                        token: receipt.token
                    )
                    return .failure(.encoderInvalidated)
                }
                return .success(receipt)
            } catch {
                clearActiveDisplayStreamID(streamID)
                return await handleDisplayActivationError(error, options: options, sessionID: sessionID)
            }
        }
    }

    private func clearActiveDisplayStreamID(_ streamID: UUID) {
        if surfaceState.activeDisplayStreamID == streamID {
            surfaceState.activeDisplayStreamID = nil
        }
    }

    private func handleDisplayActivationError(
        _ error: CaptureError,
        options: DisplayActivationOptions,
        sessionID: UUID
    ) async -> Result<CaptureSurfaceReceipt, CaptureError> {
        if error == .userStopped {
            isCaptureActive = false
            surfaceState.isCaptureSuppressedByUserStop = true
            return .failure(.userStopped)
        }
        if error == .screenRecordingPermissionDenied {
            if activeSessionID == sessionID {
                screenRecordingPermission = .notAllowed
            }
            return .failure(.screenRecordingPermissionDenied)
        }
        if options.codec == .hevc, isEncoderSetupFailure(error) {
            surfaceState.activeCodec = .h264
            let fallbackOptions = DisplayActivationOptions(
                displayID: options.displayID,
                isVirtual: options.isVirtual,
                aspect: options.aspect,
                codec: .h264,
                welcomeGate: options.welcomeGate
            )
            return await activateDisplaySurface(fallbackOptions, sessionID: sessionID)
        }
        if activeSessionID == sessionID {
            lastError = HostErrorNotice(area: .session, message: "\(error)")
        }
        return .failure(error)
    }

    func cleanupSupersededSurface(sessionID: UUID, streamID: UUID, token: SurfaceToken) async {
        if surfaceState.activeWindowStreamID == streamID {
            surfaceState.activeWindowStreamID = nil
        }
        if surfaceState.activeDisplayStreamID == streamID {
            surfaceState.activeDisplayStreamID = nil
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
              isHosting, activeSessionID == sessionID
        else { return }
        guard let activeOutcome = surfaceState.activeOutcome,
              case let .display(activeInfo) = activeOutcome.surface,
              !displays.contains(where: { $0.id == activeInfo.displayID })
        else {
            await sendControl(.displaysUpdated(displays), sessionID: sessionID, on: arbiter)
            return
        }
        await withPendingSurfaceActivation(sessionID: sessionID, on: arbiter) {
            let opEpoch = beginSurfaceOperation()
            let vanishedToken = try? SurfaceToken(sessionID: sessionID, revision: activeOutcome.surfaceRevision)
            await inputEngine.invalidateSurface(sessionID: sessionID, token: vanishedToken, reason: .captureFailed)
            if isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) {
                surfaceState.activeDisplayStreamID = nil
                await captureCoordinator.stop(ownerID: sessionID)
            }
            if isHosting, activeSessionID == sessionID {
                await pushLatestDisplays(sessionID: sessionID, on: arbiter)
            }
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
    }

    func pushLatestDisplays(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, let displays = await listAdvertisedDisplays(for: sessionID),
              isHosting, activeSessionID == sessionID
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
                || displayVendorNumber(display.id) != CoreGraphicsVirtualDisplayDriver.vendorID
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
