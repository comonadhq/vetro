import Foundation
import NetworkAdapters

extension HostSessionController {
    func letGo(of sessionID: UUID) async {
        await serializeOnInputPolicyQueue { [weak self] in
            guard let self, activeSessionID == sessionID, let host = sessionArbiter,
                  await inputEngine.hasHeldInputs
            else {
                return
            }
            await inputEngine.releaseHeldInputsIfNeeded(reason: .phoneSilent)
            sendNewest(.device(.letGo), of: \.lifts, sessionID: sessionID, on: host)
        }
    }

    func tellThePhoneOfALift(sessionID: UUID, on host: HostSessionArbiter) async {
        guard await inputEngine.takeUntoldLift(),
              await host.negotiatedFeatures(for: sessionID)?.contains(.gamepad) == true
        else {
            return
        }
        sendNewest(.device(.letGo), of: \.lifts, sessionID: sessionID, on: host)
    }
}
