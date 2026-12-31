import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func tellThePhoneIfAskIsOn() {
        guard let sessionID = activeSessionID, let host = sessionArbiter else {
            return
        }
        answers.askReadiness.run { [weak self] in
            guard let features = await host.negotiatedFeatures(for: sessionID),
                  features.contains([.ask, .askReadiness]),
                  let self, self.activeSessionID == sessionID, self.activeSessionWelcomeSent
            else {
                return
            }
            await self.sendControl(.askReadiness(isOn: self.ask.isOn), sessionID: sessionID, on: host)
        }
    }
}
