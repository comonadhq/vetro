import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    var currentInputBlock: InputBlockReason? {
        if power.powerControlPort.isScreenLockedForInput() {
            return .screenLocked
        }
        if surfaceState.isCaptureSuppressedByUserStop {
            return .sharingStopped
        }
        if isForcedViewOnly {
            return .accessibilityMissing
        }
        if isScreenRecordingUnavailable {
            return .screenRecordingMissing
        }
        if isViewOnly {
            return .viewOnly
        }
        if power.powerControlPort.isSecureEventInputEnabled() {
            return .passwordField
        }
        return nil
    }

    func publishInputBlockIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.inputBlockReasons),
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent
        else {
            return
        }
        let block = currentInputBlock
        guard surfaceState.lastSentInputBlock != block else {
            return
        }
        surfaceState.lastSentInputBlock = block
        await sendControl(.inputBlock(block), sessionID: sessionID, on: host)
    }
}
