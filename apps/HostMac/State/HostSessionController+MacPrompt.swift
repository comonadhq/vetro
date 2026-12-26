import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func publishMacPromptIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        guard await host.negotiatedFeatures(for: sessionID)?.contains(.macPrompts) == true,
              isHosting, activeSessionID == sessionID
        else {
            return
        }
        let shown = power.powerControlPort.isScreenLockedForInput() ? nil : macPromptFinder.openPrompt()
        let open = surfaceState.macPromptNews.take(shown, at: approvalDesk.monotonicNow())
        guard open != surfaceState.lastSentMacPrompt else {
            return
        }
        surfaceState.lastSentMacPrompt = open
        await sendControl(.macPrompt(open?.prompt), sessionID: sessionID, on: host)
    }
}
