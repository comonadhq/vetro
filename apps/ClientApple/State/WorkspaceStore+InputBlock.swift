import CoreProtocol
import Foundation

extension WorkspaceStore {
    var inputBlockReason: InputBlockReason? {
        guard connectionState.isConnected else {
            return nil
        }
        if macUnlockState.hostLockState?.isScreenLocked == true {
            return .screenLocked
        }
        return screenState.reportedBlock ?? (connectionState.isHostInputEnabled ? nil : .viewOnly)
    }

    var visibleInputBlock: InputBlockReason? {
        screenState.isBlockNoticeVisible && !faceIDLockController.shouldBlockVideoFrames ? inputBlockReason : nil
    }

    func handleIncomingInputBlock(_ reason: InputBlockReason?) {
        screenState.reportedBlock = reason
        if reason != nil {
            screenState.blockCount += 1
        }
        if reason == .sharingStopped {
            displayFocusState.surfaceNoticeBanner = nil
        }
    }

    func keepsStopReason(for outcome: SurfaceOutcome) -> Bool {
        inputBlockReason == .sharingStopped && (outcome.rejection != nil || outcome.surfaceRevision == 0)
    }

    func showMacLock() async {
        showInputBlockNotice()
        try? await Task.sleep(for: firstScreen.windowsPause)
        guard connectionState.isConnected, inputBlockReason == nil else {
            return
        }
        let isKnown = negotiatedProtocolFeatures?.contains(.biometricLockScreenUnlock) == true
        macUnlockState.isFailureNotice = !isKnown
        macUnlockState.noticeMessage = isKnown
            ? "The Mac is not locked. You can use it now."
            : LocalizedStringResource(stringLiteral: FunctionBlock.olderMacApp.text)
    }

    func showInputBlockNotice() {
        guard inputBlockReason != nil, !screenState.isBlockNoticeVisible else {
            return
        }
        screenState.isBlockNoticeVisible = true
    }

    func dismissInputBlockNotice() {
        screenState.isBlockNoticeVisible = false
    }
}
