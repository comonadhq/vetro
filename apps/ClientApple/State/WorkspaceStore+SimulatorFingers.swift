import CoreProtocol
import Foundation

struct ClientDevices {
    var simulator = SimulatorState.notInFront
    var pictureTool: PictureTool?
    var offersPencil = false
    var gamepad = ClientGamepad()
    var microphone = ClientMicrophone()
}

struct DeviceTouches {
    var owners = TouchOwners()
    var simulatorFingers = SimulatorFingerEngine()
    var landing: Task<Void, Never>?
    var hasFingersOnTheMac = false
    var pencil = PencilTouches()
    var gamepad = GamepadTouches()
    var hasOfferedController = false
    var hasOfferedPencil = false
    var holdSign = HoldSign()

    var holdsTheButton: Bool {
        simulatorFingers.holdsTheButton || pencil.engine.mode == .down
    }
}

extension InputEvent {
    var isRelease: Bool {
        switch self {
        case .pointerButton(_, isDown: false, _, _), .device(.simulatorFingers(nil)),
             .device(.pencil(.up)), .device(.pencil(.cancel)), .device(.pencil(.leave)),
             .device(.gameMouse(.button(_, isDown: false))), .device(.gamepad(.neutral)): true
        default: false
        }
    }
}

extension WorkspaceStore {
    var simulatorState: SimulatorState? {
        negotiatedProtocolFeatures?.contains(.simulatorFingers) == true ? productivity.devices.simulator : nil
    }

    var wantsSimulatorFingers: Bool {
        productivity.devices.pictureTool == .simulatorFingers
    }

    var showsSimulatorFingers: Bool {
        screenState.searchedFunction == .simulatorFingers
            || simulatorState.map { $0 != .notInFront || wantsSimulatorFingers } == true
    }

    var usesSimulatorFingers: Bool {
        wantsSimulatorFingers && simulatorState == .ready
            && connectionState.isConnected && isEffectiveInputEnabled
    }

    var pictureMode: VetroFunction? {
        switch pictureTool {
        case .pencil: .pencil
        case .simulatorFingers: .simulatorFingers
        case nil: nil
        }
    }

    func applyDeviceMessage(_ message: DeviceMessage) {
        switch message {
        case let .macHardwareIcon(icon):
            receiveMacIcon(icon)
        case let .simulatorState(state):
            let lift = cancelSimulatorFingers()
            enqueueInputEvents(lift, allowWhileViewOnly: true, allowWhileUnfocused: true)
            productivity.devices.simulator = state
        case let .microphoneListeners(listeners):
            microphoneListenersChanged(to: listeners)
        case .letGo:
            macLetGo()
        case let .companionResult(id, result):
            receiveCompanion(result, id: id)
        case .microphone, .holding, .companion, .requestMacHardwareIcon:
            break
        }
    }

    func setSimulatorFingers(isOn: Bool) {
        setPictureTool(.simulatorFingers, isOn: isOn)
    }

    func endSimulatorFingers() {
        if !asksForTheDropFirst() {
            setSimulatorFingers(isOn: false)
        }
    }

    func simulatorFingersBegan(_ fingers: [SimulatorFingerEngine.Finger]) {
        pictureTouched()
        pausePictureMotion()
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let events = productivity.deviceTouches.simulatorFingers.began(fingers)
        if case .device(.simulatorFingers) = events.last {
            let keys = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
            enqueueInputEvents(keys, allowWhileViewOnly: true, allowWhileUnfocused: true)
            enqueueCancelIndirectPointerButtons()
        }
        sendDeviceTouches(events)
        productivity.deviceTouches.landing?.cancel()
        guard productivity.deviceTouches.simulatorFingers.isLanding else {
            return
        }
        productivity.deviceTouches.landing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SimulatorFingerEngine.landingSeconds))
            guard let self, !Task.isCancelled else {
                return
            }
            sendDeviceTouches(productivity.deviceTouches.simulatorFingers.landed())
        }
    }

    func ignoreSimulatorFingers(_ fingers: [SimulatorFingerEngine.Finger]) {
        productivity.deviceTouches.landing?.cancel()
        sendDeviceTouches(productivity.deviceTouches.simulatorFingers.ignored(fingers))
    }

    func simulatorFingersMoved(_ fingers: [SimulatorFingerEngine.Finger]) {
        sendDeviceTouches(productivity.deviceTouches.simulatorFingers.moved(fingers))
    }

    func simulatorFingersEnded(_ fingers: [SimulatorFingerEngine.Finger]) {
        sendDeviceTouches(productivity.deviceTouches.simulatorFingers.ended(fingers))
    }

    func liftDeviceTouches() {
        let releases = cancelDeviceTouches()
        enqueueInputEvents(releases, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func cancelDeviceTouches() -> [InputEvent] {
        defer { noteDeviceTouch() }
        return cancelSimulatorFingers() + cancelPencil() + cancelGamepad()
    }

    private func cancelSimulatorFingers() -> [InputEvent] {
        productivity.deviceTouches.landing?.cancel()
        productivity.deviceTouches.owners.drop([.simulatorFingers])
        defer { noteDeviceTouch() }
        return productivity.deviceTouches.simulatorFingers.cancel()
    }

    func noteDeviceTouch() {
        let hasTouch = productivity.deviceTouches.simulatorFingers.mode != .idle
            || productivity.deviceTouches.pencil.engine.mode == .down
        if screenState.hasDeviceTouch != hasTouch {
            screenState.hasDeviceTouch = hasTouch
            handChanged()
        }
        tellHoldersOfTakenButtons()
    }

    func recordDispatchedInput(_ input: DeviceInput) {
        switch input {
        case let .simulatorFingers(fingers):
            productivity.deviceTouches.hasFingersOnTheMac = fingers != nil
        case let .pencil(input):
            recordDispatchedPencil(input)
        case let .gameMouse(mouse):
            recordDispatchedGameMouse(mouse)
        case let .gamepad(state):
            productivity.deviceTouches.gamepad.direct.isHeld = state != .neutral
        }
    }

    func shouldForwardRelease(_ input: DeviceInput) -> Bool {
        switch input {
        case .simulatorFingers:
            defer { recordDispatchedInput(input) }
            return productivity.deviceTouches.hasFingersOnTheMac
        case let .pencil(pencil):
            return shouldForwardPencilRelease(pencil)
        case let .gameMouse(mouse):
            return shouldForwardGameMouseRelease(mouse)
        case let .gamepad(state):
            guard state == .neutral else { return false }
            defer { recordDispatchedInput(input) }
            return productivity.deviceTouches.gamepad.direct.isHeld
        }
    }

    private func sendDeviceTouches(_ events: [InputEvent]) {
        for case let .pointerMove(x, y) in events {
            cursorState.applyAbsolutePosition(normalizedX: CGFloat(x), normalizedY: CGFloat(y), isFromMouse: false)
        }
        noteDeviceTouch()
        for event in events {
            enqueueTrackpadOutput(TrackpadGestureOutput(events: [event], haptic: nil), scrollSource: .directPicture)
        }
    }
}
