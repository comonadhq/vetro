import CoreProtocol
import Foundation

struct ClientDevices {
    var simulator = SimulatorState.notInFront
    var wantsSimulatorFingers = false
    var wantsPencil = false
    var gamepad = ClientGamepad()
    var microphone = ClientMicrophone()
}

struct DeviceTouches {
    var simulatorFingers = SimulatorFingerEngine()
    var landing: Task<Void, Never>?
    var hasFingersOnTheMac = false
    var pencil = PencilTouches()
    var gamepad = GamepadTouches()
    var hasOfferedController = false
}

enum SimulatorFingersPreference {
    private static let key = "uk.co.comonad.vetro.client.simulatorFingers"

    static func load(from defaults: UserDefaults?) -> Bool {
        defaults?.bool(forKey: key) ?? false
    }

    static func save(_ isOn: Bool, to defaults: UserDefaults?) {
        defaults?.set(isOn, forKey: key)
    }
}

extension InputEvent {
    var isRelease: Bool {
        switch self {
        case .pointerButton(_, isDown: false, _, _), .device(.simulatorFingers(nil)),
             .device(.pencil(.up)), .device(.pencil(.cancel)), .device(.pencil(.leave)),
             .device(.gameMouse(.button(_, isDown: false))): true
        default: false
        }
    }
}

extension WorkspaceStore {
    var simulatorState: SimulatorState? {
        negotiatedProtocolFeatures?.contains(.simulatorFingers) == true ? productivity.devices.simulator : nil
    }

    var wantsSimulatorFingers: Bool {
        productivity.devices.wantsSimulatorFingers
    }

    var showsSimulatorSwitch: Bool {
        shownFunction == .simulatorFingers
            || simulatorState.map { $0 != .notInFront || wantsSimulatorFingers } == true
    }

    var usesSimulatorFingers: Bool {
        wantsSimulatorFingers && simulatorState == .ready
            && connectionState.isConnected && isEffectiveInputEnabled && !drawsWithPencil
    }

    var pictureMode: VetroFunction? {
        drawsWithPencil ? .pencil : usesSimulatorFingers ? .simulatorFingers : nil
    }

    var hasOtherPictureTouch: Bool {
        !pictureTouchEngine.activeTouches.isEmpty || !trackpadEngine.activeTouches.isEmpty
    }

    func applyDeviceMessage(_ message: DeviceMessage) {
        switch message {
        case let .simulatorState(state):
            let lift = cancelSimulatorFingers()
            enqueueInputEvents(lift, allowWhileViewOnly: true, allowWhileUnfocused: true)
            productivity.devices.simulator = state
        case let .microphoneListeners(listeners):
            microphoneListenersChanged(to: listeners)
        case .microphone:
            break
        }
    }

    func setSimulatorFingers(isOn: Bool) {
        releaseHeldTouches()
        productivity.devices.wantsSimulatorFingers = isOn
        SimulatorFingersPreference.save(isOn, to: productivityConfig.toolbarDefaults)
    }

    func endSimulatorFingers() {
        setSimulatorFingers(isOn: false)
    }

    func simulatorFingersBegan(_ fingers: [SimulatorFingerEngine.Finger]) {
        pictureTouched()
        pausePictureMotion()
        cancelScrollMomentum(emitEndedIfDispatched: true)
        sendDeviceTouches(productivity.deviceTouches.simulatorFingers.began(fingers))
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
        defer { noteDeviceTouch() }
        return productivity.deviceTouches.simulatorFingers.cancel()
    }

    func noteDeviceTouch() {
        let hasTouch = productivity.deviceTouches.simulatorFingers.mode != .idle
            || productivity.deviceTouches.pencil.engine.mode == .down
        if screenState.hasDeviceTouch != hasTouch {
            screenState.hasDeviceTouch = hasTouch
        }
    }

    func recordDispatchedInput(_ input: DeviceInput) {
        switch input {
        case let .simulatorFingers(fingers):
            productivity.deviceTouches.hasFingersOnTheMac = fingers != nil
        case let .pencil(input):
            recordDispatchedPencil(input)
        case let .gameMouse(mouse):
            recordDispatchedGameMouse(mouse)
        case .gamepad:
            break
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
        case .gamepad:
            return true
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
