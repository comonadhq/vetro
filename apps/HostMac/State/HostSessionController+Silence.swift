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
            Task { await sendControl(.device(.letGo), sessionID: sessionID, on: host) }
        }
    }
}
