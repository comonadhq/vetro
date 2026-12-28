import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@Suite("The gamepad on the phone", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct GamepadTests {
    @Test("The controls press keys and mouse buttons, and each lift goes out [control:client-gamepad-keys]")
    func controlsPressKeys() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let stick = SyntheticDirectTouch(location: CGPoint(x: 200, y: 200))
        let fire = SyntheticDirectTouch(location: middle(.rightTrigger, of: pad))
        pad.touchesBegan([stick], with: nil)
        stick.location = CGPoint(x: 200, y: 200 - 48 * 1.6)
        pad.touchesMoved([stick], with: nil)
        pad.touchesBegan([fire], with: nil)
        #expect(store.productivity.gamepadLook.pressed == [.moveUp, .leftStick, .rightTrigger])
        pad.touchesEnded([stick], with: nil)
        pad.touchesEnded([fire], with: nil)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [
            .key(scancode: MacKeycodeMap.shift, isDown: true, modifiers: .shift),
            .key(scancode: MacKeycodeMap.keyW, isDown: true, modifiers: .shift),
            .device(.gameMouse(.button(.left, isDown: true))),
            .key(scancode: MacKeycodeMap.keyW, isDown: false, modifiers: .shift),
            .key(scancode: MacKeycodeMap.shift, isDown: false, modifiers: []),
            .device(.gameMouse(.button(.left, isDown: false)))
        ])
        #expect(store.productivity.gamepadLook.pressed.isEmpty)
    }

    @Test("Each end lifts all keys and buttons one time [control:client-gamepad-release]", arguments: End.allCases)
    private func eachEndLiftsAll(end: End) async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        let fingers = [GamepadControl.a, .leftTrigger, .directions].map { control in
            SyntheticDirectTouch(location: middle(control, of: pad))
        }
        fingers[2].location.y -= 30
        pad.touchesBegan(Set(fingers), with: nil)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone).count == 3)
        switch end {
        case .tool: store.selectScreenTool(.touch)
        case .panel: store.setGamepad(isOn: false)
        case .picture: store.setGamepadTouchesPicture(true)
        case .places: store.setGamepadMoving(true)
        case .controller: store.controllerConnected(true)
        case .sheet: await store.setModalPresented(true)
        case .otherApp:
            try GamepadSettings(turnSpeed: 2).save(app: app("other"), to: store.productivityConfig.toolbarDefaults)
            try store.handleIncomingFrontmostApp(app("other"))
        case .viewOnly:
            try await phone.transport.enqueueInbound(.control(.setInputEnabled(false)))
            try await waitForClientCondition(label: "View-Only") { !store.isEffectiveInputEnabled }
        case .cancelled: pad.touchesCancelled(Set(fingers), with: nil)
        case .disconnect: await store.disconnect(reason: "test complete")
        }
        fingers.forEach { $0.location.x += 4 }
        pad.touchesMoved(Set(fingers), with: nil)
        pad.touchesEnded(Set(fingers), with: nil)
        try await waitForClientCondition(label: "each lift") { await inputs(of: phone).count >= 6 }
        await store.sendQueueTail?.value
        let sent = await inputs(of: phone)
        #expect(sent.count == 6)
        for lift in [
            InputEvent.key(scancode: MacKeycodeMap.space, isDown: false, modifiers: []),
            .key(scancode: MacKeycodeMap.upArrow, isDown: false, modifiers: []),
            .device(.gameMouse(.button(.right, isDown: false)))
        ] {
            #expect(sent.suffix(3).contains(lift))
        }
        #expect(!store.keyboardForwarder.heldScancodes.contains(MacKeycodeMap.space))
        await store.disconnect(reason: "test complete")
    }

    @Test("The right stick turns the view, and past its ring it goes on until the lift [control:client-gamepad-turn]")
    func rightStickTurnsTheView() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 500, y: 200))
        pad.touchesBegan([thumb], with: nil)
        thumb.location = CGPoint(x: 510, y: 195)
        pad.touchesMoved([thumb], with: nil)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [.device(.gameMouse(.turn(deltaX: 20, deltaY: -10)))])

        thumb.location = CGPoint(x: 600, y: 195)
        pad.touchesMoved([thumb], with: nil)
        try await waitForClientCondition(label: "more turns") { await inputs(of: phone).count >= 5 }
        pad.touchesEnded([thumb], with: nil)
        #expect(store.productivity.deviceTouches.gamepad.turning == nil)
        for case let .device(.gameMouse(.turn(deltaX, _))) in await inputs(of: phone) {
            #expect(deltaX > 0)
        }
    }

    @Test("A lift goes out while the picture has a fault, and a press waits for it [control:client-gamepad-fault]")
    func liftGoesOutWithoutAPicture() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let jump = SyntheticDirectTouch(location: middle(.a, of: pad))
        pad.touchesBegan([jump], with: nil)
        await store.sendQueueTail?.value
        store.videoRenderer.handleDisplayLayerFailure()
        #expect(store.readyInputSurfaceRevision == nil)
        pad.touchesEnded([jump], with: nil)
        pad.touchesBegan([SyntheticDirectTouch(location: middle(.b, of: pad))], with: nil)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [
            .key(scancode: MacKeycodeMap.space, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.space, isDown: false, modifiers: [])
        ])
        #expect(store.keyboardForwarder.gameKeys.isEmpty)
        #expect(store.productivity.gamepadLook.pressed == [.b])
    }

    @Test(
        "Outside the form, a controller changes nothing [control:client-gamepad-form]"
    )
    func controllerWaitsForTheForm() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        store.setGamepadMoving(true)
        #expect(store.showsGamepadControls)
        store.controllerConnected(true)
        store.setGamepadMoving(true)
        #expect(store.showsGamepadControls)
        store.setGamepadMoving(false)
        #expect(!store.showsGamepadControls)

        store.hardwareInputChanged(isConnected: true)
        #expect(store.screenSetup.hasGamepad)
        store.endGamepadForSessionEnd()
        store.hardwareInputChanged(isConnected: false)
        #expect(!store.screenSetup.hasGamepad)

        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        picture.frame = pad.frame
        picture.touchesBegan([SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))], with: nil)
        store.controllerConnected(true)
        #expect(store.gamepad.hasController)
        #expect(!store.pictureTouchEngine.activeTouches.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("A controller that connects gets one offer in each Session [control:client-gamepad-offer]")
    func controllerGetsOneOffer() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        store.setGamepad(isOn: false)
        store.controllerConnected(true)
        #expect(store.gamepad.offersController)
        store.setGamepad(isOn: true)
        #expect(!store.gamepad.offersController)
        #expect(!store.showsGamepadControls)
        store.setGamepad(isOn: false)
        store.controllerConnected(false)
        store.controllerConnected(true)
        #expect(!store.gamepad.offersController)
        store.endGamepadForSessionEnd()
        store.controllerConnected(true)
        #expect(store.gamepad.offersController)
        store.controllerConnected(false)
        #expect(!store.gamepad.offersController)
        await store.disconnect(reason: "test complete")
    }

    @Test("A paired controller plays, and its stick turns the view too [control:client-gamepad-controller]")
    func controllerPlays() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.controllerConnected(true)
        #expect(!store.showsGamepadControls)
        let held = GamepadState(rightStick: GamepadStick(right: 0, up: 1), buttons: .b)
        store.useGamepad { $0.controller = held }
        try await waitForClientCondition(label: "a turn") { await inputs(of: phone).count >= 3 }
        store.controllerConnected(false)
        #expect(store.showsGamepadControls)
        await store.sendQueueTail?.value
        let sent = await inputs(of: phone)
        #expect(sent.first == .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: []))
        #expect(sent.last == .key(scancode: MacKeycodeMap.keyC, isDown: false, modifiers: []))
        for case let .device(.gameMouse(.turn(deltaX, deltaY))) in sent {
            #expect(deltaX == 0)
            #expect(deltaY < 0)
        }
    }

    @Test("Each Mac app keeps its own keys and places [control:client-gamepad-app]")
    func eachAppKeepsItsKeys() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try store.handleIncomingFrontmostApp(app("racing"))
        store.changeGamepadSettings { $0.keys[.a] = .mouse(.middle) }
        store.setGamepadMoving(true)
        let start = pad.layout.frame(of: .menu)
        let finger = SyntheticDirectTouch(location: CGPoint(x: start.midX + 5, y: start.midY))
        pad.isMoving = true
        pad.touchesBegan([finger], with: nil)
        finger.location.x += 60
        pad.touchesMoved([finger], with: nil)
        pad.touchesEnded([finger], with: nil)
        #expect(store.gamepad.settings.moves == [.wide: [.menu: CGSize(width: 60, height: 0)]])
        #expect(await phone.transport.sentSurfaceInputs.isEmpty)

        try store.handleIncomingFrontmostApp(app("other"))
        #expect(store.gamepad.settings == GamepadSettings())
        try store.handleIncomingFrontmostApp(app("racing"))
        #expect(store.gamepad.settings.key(for: .a) == .mouse(.middle))
        #expect(store.gamepad.settings.key(for: .b) == .key(MacKeycodeMap.keyC))
        #expect(store.gamepad.settings.moves[.wide]?[.menu] == CGSize(width: 60, height: 0))
    }

    @Test("VoiceOver presses a control, and a tilt steers with the same keys [control:client-gamepad-tap]")
    func voiceOverPressesAControl() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.tapGamepad(GamepadControl.y.tap)
        try await waitForClientCondition(label: "the lift") { await inputs(of: phone).count == 2 }
        store.useGamepad { $0.tilt = -0.5 }
        store.useGamepad { $0.tilt = 0 }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [
            .key(scancode: MacKeycodeMap.keyE, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.keyE, isDown: false, modifiers: []),
            .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])
        ])
        for control in GamepadControl.allCases {
            #expect(!String(localized: control.title).isEmpty)
        }
        #expect(Set(GameKey.choices.map(\.title)).count == GameKey.choices.count)
        #expect(Set(GamepadKeys.standard.values).isSubset(of: GameKey.choices))
    }

    @Test("A key of another holder stays down when the gamepad lifts it [control:client-gamepad-shared-key]")
    func sharedKeyStaysDown() {
        var keyboard = PhysicalKeyboardForwarder()
        let shiftUsage: UInt16 = 0xE1
        #expect(keyboard.handlePhysicalKeyDown(hidUsageCode: shiftUsage, modifiers: .shift).count == 1)
        #expect(keyboard.holdGameKeys([MacKeycodeMap.shift, MacKeycodeMap.keyW]) == [
            .key(scancode: MacKeycodeMap.keyW, isDown: true, modifiers: .shift)
        ])
        #expect(keyboard.handlePhysicalKeyUp(hidUsageCode: shiftUsage, modifiers: []).isEmpty)
        #expect(keyboard.activeModifiers == .shift)
        #expect(keyboard.holdGameKeys([]) == [
            .key(scancode: MacKeycodeMap.keyW, isDown: false, modifiers: .shift),
            .key(scancode: MacKeycodeMap.shift, isDown: false, modifiers: [])
        ])
        _ = keyboard.holdGameKeys([MacKeycodeMap.keyW])
        #expect(keyboard.pauseAndReleaseAll(reason: .sceneInactive).count == 1)
        #expect(keyboard.holdGameKeys([MacKeycodeMap.keyW]).isEmpty)
    }

    func openPad(
        lock: FaceIDLockController? = nil, features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> (DisplayFocusClientFixture, GamepadTouchUIView) {
        let defaults = try #require(UserDefaults(suiteName: "vetro.gamepad.\(UUID().uuidString)"))
        let phone = try await makeDisplayFocusClientFixture(
            features: features,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults),
            lock: lock
        )
        phone.store.setGamepad(isOn: true)
        #expect(phone.store.showsGamepadControls)
        let layout = GamepadLayout(area: CGRect(x: 62, y: 0, width: 750, height: 381))
        let pad = GamepadTouchUIView(store: phone.store, layout: layout)
        pad.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        return (phone, pad)
    }

    func inputs(of phone: DisplayFocusClientFixture) async -> [InputEvent] {
        await phone.transport.sentSurfaceInputs.map(\.event)
    }

    func middle(_ control: GamepadControl, of pad: GamepadTouchUIView) -> CGPoint {
        let frame = pad.layout.frame(of: control)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func app(_ name: String) throws -> FrontmostAppBundleID {
        try FrontmostAppBundleID("com.example.\(name)")
    }
}

private enum End: CaseIterable {
    case tool
    case panel
    case picture
    case places
    case controller
    case sheet
    case otherApp
    case viewOnly
    case cancelled
    case disconnect
}
