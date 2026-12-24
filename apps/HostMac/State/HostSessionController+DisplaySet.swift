import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    func handleSystemDisplaysReconfigured() async {
        guard isHosting, let sessionID = activeSessionID, let arbiter = sessionArbiter,
              let displays = await listAdvertisedDisplays(for: sessionID)
        else { return }
        let inputSurface = await inputEngine.currentSurfaceState
        guard isHosting, activeSessionID == sessionID else { return }
        guard surfaceState.pendingSurfaceActivationTokens.isEmpty else {
            surfaceState.hasDeferredDisplayCheck = true
            return
        }
        guard !surfaceState.isCaptureSuppressedByUserStop,
              let activeOutcome = surfaceState.activeOutcome,
              case let .display(activeInfo) = activeOutcome.surface,
              !displays.contains(where: { $0.id == activeInfo.displayID })
        else {
            if hasActiveDisplayChanged(displays, inputSurface: inputSurface) {
                await withPendingSurfaceActivation(sessionID: sessionID, on: arbiter) {
                    await restartActiveSurface(sessionID: sessionID, on: arbiter)
                }
            }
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

    private func hasActiveDisplayChanged(_ displays: [DisplayDescriptor], inputSurface: InputSurfaceState) -> Bool {
        guard case let .display(info) = surfaceState.activeOutcome?.surface,
              let display = displays.first(where: { $0.id == info.displayID }),
              case let .ready(.display(_, _, clickArea)) = inputSurface
        else {
            return false
        }
        return display.width != UInt32(info.width) || display.height != UInt32(info.height)
            || displayBoundsResolver(info.displayID).map { $0 != clickArea } ?? false
    }
}
