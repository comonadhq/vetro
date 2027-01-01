enum ScreenHold: Hashable {
    case pairing
    case session
    case microphone
}

extension WorkspaceStore {
    var isMacPictureShown: Bool {
        connectionState.isConnected && !faceIDLockController.shouldBlockVideoFrames
    }

    func holdScreen(for hold: ScreenHold, _ isOn: Bool) {
        let wasOn = !screenHolds.isEmpty
        if isOn {
            screenHolds.insert(hold)
        } else {
            screenHolds.remove(hold)
        }
        if wasOn != !screenHolds.isEmpty {
            setScreenStaysOn(!screenHolds.isEmpty)
        }
    }
}
