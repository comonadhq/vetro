import CoreProtocol
import Foundation
import Observation
import QuartzCore

struct ClientGamepad {
    var touchesPicture = false
    var hasController = false
    var isMoving = false
    var isSheetPresented = false
    var offersController = false
    var settings = GamepadSettings()
}

@MainActor
@Observable
final class GamepadLook {
    fileprivate(set) var pressed: Set<GamepadPart> = []
    fileprivate(set) var leftThumb: GamepadTouchEngine.Thumb?
    fileprivate(set) var rightThumb: GamepadTouchEngine.Thumb?
}

struct GamepadTouches {
    static let turnInterval = Duration.milliseconds(12)
    static let tapTime = Duration.milliseconds(80)

    var engine = GamepadTouchEngine()
    var controller = GamepadState.neutral
    var spoken = GamepadState.neutral
    var tilt = 0.0
    var keys = GamepadKeys()
    var meter = TurnMeter()
    var heldButtons: Set<MouseButton> = []
    var refusedButtons: Set<MouseButton> = []
    var endedParts: Set<GamepadPart> = []
    var hasEndedTurn = false
    var buttonsOnTheMac: Set<MouseButton> = []
    var direct = DirectGamepad()
    var turning: Task<Void, Never>?

    var state: GamepadState {
        GamepadState.joined([engine.state, controller, spoken], tilt: tilt)
    }

    var controllerParts: Set<GamepadPart> {
        var keys = GamepadKeys(pressed: keys.pressed.union(endedParts))
        keys.press(controller)
        return keys.pressed
    }

    mutating func partsThatPress(canPress: Bool) -> Set<GamepadPart> {
        endedParts = canPress ? endedParts.intersection(controllerParts) : controllerParts
        hasEndedTurn = holdsTurnStick && (hasEndedTurn || !canPress)
        return canPress ? keys.pressed.subtracting(endedParts) : []
    }

    var holdsTurnStick: Bool {
        hypot(controller.rightStick.right, controller.rightStick.up) >= GamepadKeys.release
    }

    var turnRate: CGSize {
        guard engine.isIdle else {
            return engine.turnRate
        }
        guard !hasEndedTurn else {
            return .zero
        }
        return CGSize(width: controller.rightStick.right, height: -controller.rightStick.up)
    }
}

extension WorkspaceStore {
    var gamepad: ClientGamepad {
        productivity.devices.gamepad
    }

    var isGamepadKnown: Bool {
        negotiatedProtocolFeatures?.contains(.gamepad) == true
    }

    var showsGamepadControls: Bool {
        screenSetup.hasGamepad && !gamepad.touchesPicture
    }

    var playsWithGamepad: Bool {
        screenSetup.hasGamepad && isGamepadKnown && connectionState.isConnected && isEffectiveInputEnabled
    }

    func setGamepadTouchesPicture(_ touchesPicture: Bool) {
        if dragLock == .locked {
            liftDeviceTouches()
        } else {
            releaseHeldTouches()
        }
        productivity.devices.gamepad.touchesPicture = touchesPicture
        productivity.devices.gamepad.isMoving = false
    }

    func endGamepadForSessionEnd() {
        screenState.setup.hasGamepad = false
        screenState.setupBeforeHardwareInput?.hasGamepad = false
        endControllerOffer()
        productivity.devices.gamepad = ClientGamepad()
        _ = cancelGamepad()
        productivity.deviceTouches.gamepad = GamepadTouches()
        productivity.deviceTouches.hasOfferedController = false
    }

    func setGamepadSheet(isPresented: Bool) {
        productivity.devices.gamepad.isSheetPresented = isPresented
    }

    func setGamepadMoving(_ isMoving: Bool) {
        let isMoving = isMoving && blockedPanel == nil
        setGamepadTouchesPicture(!isMoving && gamepad.hasController)
        productivity.devices.gamepad.isMoving = isMoving
    }

    func setGamepad(isOn: Bool) {
        if isOn { setTabletopDeck(false) }
        var next = screenSetup
        next.hasGamepad = isOn
        applyScreenSetup(next)
        screenState.setupBeforeHardwareInput?.hasGamepad = isOn
        if isOn {
            if touchAndToolbar.hasEndedPractice {
                touchAndToolbar.practice = nil
            }
            noteUse(of: .mode(.gamepad))
        }
    }

    func endGamepad() {
        setGamepad(isOn: false)
    }

    func useGamepadTool(_ tool: GamepadTool) {
        switch tool {
        case .leave:
            if !asksForTheDropFirst() {
                endGamepad()
            }
        case .touches: switchGamepadTouches()
        case .settings: setGamepadSheet(isPresented: true)
        }
    }

    func startGamepad() {
        choosePictureTool(nil)
        endControllerOffer()
        closeSpeedCard()
        productivity.devices.gamepad.touchesPicture = gamepad.hasController
        loadGamepadSettings()
    }

    func stopMovingGamepad() {
        if gamepad.isMoving {
            setGamepadMoving(false)
        }
        productivity.devices.gamepad.isSheetPresented = false
    }

    func loadGamepadSettings(appChanged: Bool = false) {
        let settings = GamepadSettings.load(app: frontmostAppBundleID, from: productivityConfig.toolbarDefaults)
        if settings != gamepad.settings || (appChanged && usesDirectGamepad) {
            liftGamepad()
            productivity.devices.gamepad.settings = settings
        }
    }

    private func liftGamepad() {
        enqueueInputEvents(cancelGamepad(), allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func changeGamepadSettings(_ change: (inout GamepadSettings) -> Void) {
        change(&productivity.devices.gamepad.settings)
        gamepad.settings.save(app: frontmostAppBundleID, to: productivityConfig.toolbarDefaults)
    }

    func moveGamepadControl(_ control: GamepadControl, to place: CGPoint, in layout: GamepadLayout) {
        var layout = layout
        let frame = layout.frame(of: control)
        layout.move(control, by: CGSize(width: place.x - frame.midX, height: place.y - frame.midY))
        changeGamepadSettings { $0.moves[layout.shape] = layout.moves }
    }

    func controllerConnected(_ isConnected: Bool) {
        guard isConnected != gamepad.hasController else {
            return
        }
        productivity.devices.gamepad.hasController = isConnected
        endControllerOffer()
        if !screenSetup.hasGamepad {
            offerController()
        } else if dragLock != .locked {
            setGamepadTouchesPicture(isConnected)
        }
    }

    var canOfferController: Bool {
        isEffectiveInputEnabled && blockOfThePointer == nil
    }

    func offerController() {
        guard gamepad.hasController, !screenSetup.hasGamepad, isGamepadKnown, canOfferController,
              !productivity.deviceTouches.hasOfferedController
        else {
            return
        }
        productivity.deviceTouches.hasOfferedController = true
        productivity.devices.gamepad.offersController = true
    }

    func endControllerOffer() {
        productivity.devices.gamepad.offersController = false
    }

    @discardableResult
    func useGamepad(_ change: (inout GamepadTouches) -> Void) -> GamepadFeel? {
        change(&productivity.deviceTouches.gamepad)
        guard playsWithGamepad else {
            liftGamepad()
            return nil
        }
        let touches = productivity.deviceTouches.gamepad
        let before = touches.keys.pressed
        productivity.deviceTouches.gamepad.keys.press(touches.state)
        let pressed = productivity.deviceTouches.gamepad.keys.pressed
        let canPress = isWorkspaceFocused && readyInputSurfaceRevision != nil
        if usesDirectGamepad {
            updateDirectGamepad(canPress: canPress)
            showGamepad()
            return GamepadFeel.between(before, pressed)
        }
        let events = holdGamepadKeys(of: productivity.deviceTouches.gamepad.partsThatPress(canPress: canPress))
        enqueueInputEvents(events.lifts, allowWhileViewOnly: true, allowWhileUnfocused: true)
        enqueueInputEvents(events.presses)
        let step = productivity.deviceTouches.gamepad.engine.takeTurn()
        if step != .zero {
            sendTurn(productivity.deviceTouches.gamepad.meter.fingerMoved(step, speed: gamepad.settings.turnSpeed))
        }
        keepTurning()
        showGamepad()
        return GamepadFeel.between(before, pressed)
    }

    func tapGamepad(_ state: GamepadState) {
        useGamepad { $0.spoken = state }
        Task {
            try? await Task.sleep(for: GamepadTouches.tapTime)
            useGamepad { $0.spoken = .neutral }
        }
    }

    func cancelGamepad() -> [InputEvent] {
        productivity.deviceTouches.gamepad.turning?.cancel()
        productivity.deviceTouches.owners.drop([.gamepad])
        var lifts = holdGamepadKeys(of: []).lifts
        let ended = productivity.deviceTouches.gamepad
        if ended.direct.sent != .neutral || ended.direct.isHeld {
            lifts.append(.device(.gamepad(.neutral)))
        }
        productivity.deviceTouches.gamepad = GamepadTouches(
            controller: ended.controller,
            endedParts: ended.controllerParts,
            hasEndedTurn: ended.holdsTurnStick,
            buttonsOnTheMac: ended.buttonsOnTheMac,
            direct: DirectGamepad(blocked: ended.controller, isHeld: ended.direct.isHeld)
        )
        showGamepad()
        return lifts
    }

    func recordDispatchedGameMouse(_ mouse: GameMouse) {
        guard case let .button(button, isDown) = mouse else {
            return
        }
        if isDown {
            productivity.deviceTouches.gamepad.buttonsOnTheMac.insert(button)
        } else {
            productivity.deviceTouches.gamepad.buttonsOnTheMac.remove(button)
        }
    }

    func shouldForwardGameMouseRelease(_ mouse: GameMouse) -> Bool {
        guard case let .button(button, isDown: false) = mouse else {
            return true
        }
        return productivity.deviceTouches.gamepad.buttonsOnTheMac.remove(button) != nil
    }

    private func holdGamepadKeys(of pressed: Set<GamepadPart>) -> (lifts: [InputEvent], presses: [InputEvent]) {
        var keys: Set<UInt16> = []
        var buttons: Set<MouseButton> = []
        for part in pressed {
            switch gamepad.settings.key(for: part) {
            case let .key(key): keys.insert(key)
            case let .mouse(button): buttons.insert(button)
            case nil: break
            }
        }
        let held = productivity.deviceTouches.gamepad.heldButtons
        buttons.subtract(refusedButtons(of: buttons.subtracting(held), down: buttons))
        if buttons.subtracting(held).contains(.left), dragLock == .ready {
            dropLockedItem()
        }
        productivity.deviceTouches.gamepad.heldButtons = buttons
        handChanged()
        let lifted = held.subtracting(buttons).map { GameMouse.button($0, isDown: false) }
        let down = buttons.subtracting(held).map { GameMouse.button($0, isDown: true) }
        let events = keyboardForwarder.holdGameKeys(keys) + (lifted + down).map { .device(.gameMouse($0)) }
        return (events.filter(\.isGameLift), events.filter { !$0.isGameLift })
    }

    private func refusedButtons(of new: Set<MouseButton>, down: Set<MouseButton>) -> Set<MouseButton> {
        var refused = productivity.deviceTouches.gamepad.refusedButtons.intersection(down)
        if !new.isSubset(of: refused), asksForTheDropFirst() {
            refused.formUnion(new)
        }
        refused.formUnion(new.intersection(buttonsTaken(from: .gamepad)))
        productivity.deviceTouches.gamepad.refusedButtons = refused
        return refused
    }

    private func sendTurn(_ turn: GameMouse?) {
        if let turn {
            enqueueInputEvents([.device(.gameMouse(turn))])
        }
    }

    private func keepTurning() {
        let touches = productivity.deviceTouches.gamepad
        guard touches.turnRate != .zero else {
            touches.turning?.cancel()
            productivity.deviceTouches.gamepad.turning = nil
            return
        }
        guard touches.turning == nil else {
            return
        }
        productivity.deviceTouches.gamepad.turning = Task { [weak self] in
            var last = CACurrentMediaTime()
            while await (try? Task.sleep(for: GamepadTouches.turnInterval)) != nil, let self, playsWithGamepad {
                let now = CACurrentMediaTime()
                let rate = productivity.deviceTouches.gamepad.turnRate
                let speed = gamepad.settings.turnSpeed
                sendTurn(productivity.deviceTouches.gamepad.meter.stickHeld(rate, for: now - last, speed: speed))
                last = now
            }
        }
    }

    private func showGamepad() {
        let look = productivity.gamepadLook
        let touches = productivity.deviceTouches.gamepad
        if look.pressed != touches.keys.pressed {
            look.pressed = touches.keys.pressed
        }
        if look.leftThumb != touches.engine.leftThumb {
            look.leftThumb = touches.engine.leftThumb
        }
        if look.rightThumb != touches.engine.rightThumb {
            look.rightThumb = touches.engine.rightThumb
        }
    }
}

private extension InputEvent {
    var isGameLift: Bool {
        switch self {
        case .key(_, isDown: false, _, _), .device(.gameMouse(.button(_, isDown: false))): true
        case .key, .pointerMove, .pointerButton, .scroll, .dictatedText, .typedText, .systemAction, .contentZoom,
             .device:
            false
        }
    }
}
