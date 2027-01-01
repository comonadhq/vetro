import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func handleSetOnlyThisDisplay(
        requestID: UUID,
        isOn: Bool,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        if isOn {
            guard await allowVirtualDisplayRequest(requestID: requestID, sessionID: sessionID, on: host) else {
                return
            }
        }
        let opEpoch = beginSurfaceOperation()
        await withPendingSurfaceActivation(sessionID: sessionID, on: host) {
            await inputEngine.invalidateSurface(sessionID: sessionID, reason: .selection)
            let rejection = await applyOnlyThisDisplay(isOn: isOn, sessionID: sessionID)
            await publishOnlyThisDisplay(sessionID: sessionID)
            await fallbackToAvailableDisplay(
                DisplayFallbackRequest(
                    requestID: requestID,
                    opEpoch: opEpoch,
                    reason: .captureFailed,
                    rejection: rejection,
                    sessionID: sessionID
                ),
                on: host
            )
        }
    }

    private func applyOnlyThisDisplay(isOn: Bool, sessionID: UUID) async -> SurfaceRejectionReason? {
        guard isOn else {
            await onlyThisDisplay?.turnOff()
            return nil
        }
        guard let onlyThisDisplay,
              let displayID = await virtualDisplayManager.activeVirtualDisplayID(for: sessionID),
              await onlyThisDisplay.turnOn(displayID: displayID, onEnd: { [weak self] in
                  await self?.publishOnlyThisDisplay(sessionID: sessionID)
              })
        else {
            return surfaceState.isCaptureSuppressedByUserStop ? .captureFailed : .modeApplyRejected
        }
        let access = await evaluateInteractiveAccess(
            forSession: sessionID,
            requireWelcomeSent: false,
            needsPicture: false
        )
        guard access == .allowed, !surfaceState.isCaptureSuppressedByUserStop else {
            await onlyThisDisplay.turnOff()
            return surfaceState.isCaptureSuppressedByUserStop ? .captureFailed : .viewOnlyBlocked
        }
        return nil
    }

    private func publishOnlyThisDisplay(sessionID: UUID) async {
        guard let onlyThisDisplay, let sessionArbiter,
              await sessionArbiter.negotiatedFeatures(for: sessionID)?.contains(.onlyThisDisplay) == true
        else {
            return
        }
        let isOn = await onlyThisDisplay.isOn
        guard activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        await sendControl(.onlyThisDisplayState(isOn: isOn), sessionID: sessionID, on: sessionArbiter)
    }
}
