import CoreProtocol
import UIKit

struct ClientScreenState {
    var setup = ScreenSetup.firstUse(isPad: false)
    var setupBeforeHardwareInput: ScreenSetup?
    var reportedBlock: InputBlockReason?
    var isBlockNoticeVisible = false
}

extension WorkspaceStore {
    var screenSetup: ScreenSetup {
        screenState.setup
    }

    func selectScreenTool(_ tool: ScreenTool) {
        screenState.setupBeforeHardwareInput = nil
        applyScreenSetup(screenSetup.selecting(tool))
        if let hostKey = activeConnectedHostPublicKeyHex {
            ScreenSetupPreference.save(screenSetup, hostKey: hostKey, to: productivityConfig.toolbarDefaults)
        }
    }

    func restoreScreenSetup(isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) {
        let saved = activeConnectedHostPublicKeyHex.flatMap {
            ScreenSetupPreference.load(hostKey: $0, from: productivityConfig.toolbarDefaults)
        }
        let setup = saved ?? .firstUse(isPad: isPad)
        if screenState.setupBeforeHardwareInput != nil {
            screenState.setupBeforeHardwareInput = setup
            applyScreenSetup(setup.forHardwareInput)
        } else {
            applyScreenSetup(setup)
        }
    }

    func hardwareInputChanged(isConnected: Bool) {
        if isConnected, screenState.setupBeforeHardwareInput == nil {
            screenState.setupBeforeHardwareInput = screenSetup
            applyScreenSetup(screenSetup.forHardwareInput)
        } else if !isConnected, let previous = screenState.setupBeforeHardwareInput {
            screenState.setupBeforeHardwareInput = nil
            applyScreenSetup(previous)
        }
    }

    func applyScreenSetup(_ next: ScreenSetup) {
        let previous = screenSetup
        guard previous != next else {
            return
        }
        screenState.setup = next
        guard previous.model != next.model || previous.view != next.view else {
            return
        }
        releaseHeldTouches()
    }

    private func releaseHeldTouches() {
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let picture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(picture, scrollSource: .directPicture)
        let trackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(trackpad, scrollSource: .trackpad)
    }
}
