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
        if menus.isSheetPresented {
            searchMenus()
        }
        if reason == .sharingStopped {
            displayFocusState.surfaceNoticeBanner = nil
        }
    }

    func keepsStopReason(for outcome: SurfaceOutcome) -> Bool {
        inputBlockReason == .sharingStopped && (outcome.rejection != nil || outcome.surfaceRevision == 0)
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
