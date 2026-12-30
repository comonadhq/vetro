import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func publishMacPromptIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let features = await host.negotiatedFeatures(for: sessionID),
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
        updateMacHandoff()
        guard features.contains(.macPrompts) else {
            return
        }
        await sendControl(.macPrompt(open?.prompt.forPeer(with: features)), sessionID: sessionID, on: host)
    }

    func updateMacHandoff() {
        let block = surfaceState.lastSentInputBlock
        let prompt = surfaceState.lastSentMacPrompt?.prompt
        let previous = surfaceState.handoff.id
        if let event = surfaceState.handoff.update(block: block, prompt: prompt) {
            history.record(event, reference: surfaceState.handoff.id ?? previous)
        }
        if previous != surfaceState.handoff.id {
            productivity.clipboardEchoGuard.baseline(changeCount: hostPasteboard.changeCount)
            if surfaceState.handoff.id != nil {
                productivity.clipboardHandoffGeneration &+= 1
                stopHostClipboardImage(cancelIncoming: true)
            }
        }
    }
}
