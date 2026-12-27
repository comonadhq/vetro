import Foundation

extension WorkspaceStore {
    var dragLock: DragLockCue {
        cursorState.dragLock
    }

    func lockDrag() -> Bool {
        guard canUseOnScreenKeys, blockOfThePointer == nil else {
            showInputBlockNotice()
            return false
        }
        return trackpadEngine.lockDrag(cursor: &cursorState).haptic != nil
    }

    @discardableResult
    func dropLockedItem() -> Bool {
        let output = trackpadEngine.dropLockedItem(cursor: &cursorState)
        guard output.haptic != nil else {
            return false
        }
        enqueueTrackpadOutput(output)
        return true
    }

    func useController() {
        if !asksForTheDropFirst() {
            setGamepad(isOn: true)
        }
    }

    func switchGamepadTouches() {
        if !asksForTheDropFirst() {
            setGamepadTouchesPicture(!gamepad.touchesPicture)
        }
    }
}
