import CoreProtocol

struct DirectGamepad {
    var blocked = GamepadState.neutral
    var isHeld = false
    var sent = GamepadState.neutral

    mutating func releasedParts(of controller: GamepadState) -> GamepadState {
        var free = controller
        blocked.buttons.formIntersection(controller.buttons)
        free.buttons.subtract(blocked.buttons)
        if controller.leftStick == .center { blocked.leftStick = .center }
        if controller.rightStick == .center { blocked.rightStick = .center }
        if controller.leftTrigger == 0 { blocked.leftTrigger = 0 }
        if controller.rightTrigger == 0 { blocked.rightTrigger = 0 }
        if blocked.leftStick != .center { free.leftStick = .center }
        if blocked.rightStick != .center { free.rightStick = .center }
        if blocked.leftTrigger != 0 { free.leftTrigger = 0 }
        if blocked.rightTrigger != 0 { free.rightTrigger = 0 }
        return free
    }
}

extension WorkspaceStore {
    var canUseDirectGamepad: Bool {
        negotiatedProtocolFeatures?.contains([.gamepad, .directGamepad]) == true
    }

    var usesDirectGamepad: Bool {
        canUseDirectGamepad && gamepad.settings.directGamepad == true
    }

    func setDirectGamepad(_ enabled: Bool) {
        guard canUseDirectGamepad, enabled != usesDirectGamepad else { return }
        enqueueInputEvents(cancelGamepad(), allowWhileViewOnly: true, allowWhileUnfocused: true)
        changeGamepadSettings { $0.directGamepad = enabled }
    }

    func updateDirectGamepad(canPress: Bool) {
        guard canPress else {
            enqueueInputEvents(cancelGamepad(), allowWhileViewOnly: true, allowWhileUnfocused: true)
            return
        }
        let touches = productivity.deviceTouches.gamepad
        let controller = productivity.deviceTouches.gamepad.direct.releasedParts(of: touches.controller)
        let state = GamepadState.joined([touches.engine.directState, controller, touches.spoken], tilt: touches.tilt)
        _ = productivity.deviceTouches.gamepad.engine.takeTurn()
        guard state != touches.direct.sent else { return }
        productivity.deviceTouches.gamepad.direct.sent = state
        enqueueInputEvents([.device(.gamepad(state))])
    }
}
