import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    func handleSystemDisplaysReconfigured() async {
        await moveBlackScreensToTheDisplays()
        guard isHosting, let sessionID = activeSessionID, let arbiter = sessionArbiter,
              let displays = await listAdvertisedDisplays(for: sessionID)
        else { return }
        let inputSurface = await inputEngine.currentSurfaceState
        guard isHosting, activeSessionID == sessionID else { return }
        guard activeSessionWelcomeSent, surfaceState.pendingSurfaceActivationTokens.isEmpty else {
            surfaceState.hasDeferredDisplayCheck = true
            return
        }
        guard !surfaceState.isCaptureSuppressedByUserStop,
              let activeOutcome = surfaceState.activeOutcome,
              case let .display(activeInfo) = activeOutcome.surface,
              !displays.contains(where: { $0.id == activeInfo.displayID })
        else {
            guard isFirstDisplay(displays) || hasActiveDisplayChanged(displays, inputSurface: inputSurface) else {
                await sendControl(.displaysUpdated(displays), sessionID: sessionID, on: arbiter)
                return
            }
            await withPendingSurfaceActivation(sessionID: sessionID, on: arbiter) {
                await restartActiveSurface(sessionID: sessionID, on: arbiter)
            }
            await pushLatestDisplays(sessionID: sessionID, on: arbiter)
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

    func runDeferredWindowFallbackIfNeeded() async {
        guard surfaceState.hasDeferredWindowFallback,
              surfaceState.pendingSurfaceActivationTokens.isEmpty else { return }
        surfaceState.hasDeferredWindowFallback = false
        guard surfaceState.activeDisplayStreamID == nil, surfaceState.activeWindowStreamID == nil,
              !surfaceState.isCaptureSuppressedByUserStop,
              let sessionID = activeSessionID, let arbiter = sessionArbiter
        else { return }
        await handleFocusedWindowGeometryInvalidated(sessionID: sessionID, on: arbiter)
    }

    func runDeferredDisplayCheckIfNeeded() async {
        guard activeSessionWelcomeSent, surfaceState.hasDeferredDisplayCheck,
              surfaceState.pendingSurfaceActivationTokens.isEmpty
        else { return }
        surfaceState.hasDeferredDisplayCheck = false
        await handleSystemDisplaysReconfigured()
    }

    var showsPictureOfTheMac: Bool {
        switch surfaceState.activeOutcome?.surface {
        case let .display(info): !info.isVirtual
        case .window: true
        case .unavailable, nil: false
        }
    }

    func endUnseenVirtualDisplay(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        let checker = accessibilityChecker
        await withPendingSurfaceActivation(sessionID: sessionID, on: host) {
            _ = await prepareWindows(for: nil, sessionID: sessionID)
            let result = await virtualDisplayManager.releaseIfAuthorized(ownerID: sessionID) {
                checker.isAccessibilityTrusted()
            }
            guard isHosting, activeSessionID == sessionID else { return }
            let rejection: SurfaceRejectionReason
            switch result {
            case let .released(receipt):
                surfaceState.lastReleaseReceipt = receipt
                surfaceState.activeVirtualAspect = nil
                surfaceState.activeVirtualRequest = nil
                await handleRequestSurfaceSync(requestID: requestID, sessionID: sessionID, on: host)
                return
            case .unauthorized:
                _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
                rejection = .viewOnlyBlocked
            case .timedOutUnstarted:
                rejection = .virtualDisplayUnavailable
            }
            await rejectPreservingCurrentSurface(
                requestID: requestID,
                rejection: rejection,
                sessionID: sessionID,
                on: host
            )
        }
    }

    func handleRequestSurfaceSync(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        await pushLatestDisplays(sessionID: sessionID, on: host)
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        let current = surfaceState.activeOutcome ?? SurfaceOutcome.unavailable(.noDisplays, requestID: requestID)
        if let synced = try? SurfaceOutcome(
            requestID: requestID,
            surfaceRevision: current.surfaceRevision,
            surface: current.surface
        ) {
            await sendControl(.surfaceChanged(synced), sessionID: sessionID, on: host)
        }
    }

    private func isFirstDisplay(_ displays: [DisplayDescriptor]) -> Bool {
        surfaceState.activeOutcome?.surface == .unavailable(.noDisplays) && !displays.isEmpty
    }

    private func hasActiveDisplayChanged(_ displays: [DisplayDescriptor], inputSurface: InputSurfaceState) -> Bool {
        guard case let .display(info) = surfaceState.activeOutcome?.surface,
              let display = displays.first(where: { $0.id == info.displayID }),
              case let .ready(.display(_, _, clickArea)) = inputSurface
        else {
            return false
        }
        return display.width != UInt32(info.width) || display.height != UInt32(info.height)
            || info.isVirtual && display.scaleFactor != info.scaleFactor
            || displayBoundsResolver(info.displayID).map { $0 != clickArea } ?? false
    }
}
