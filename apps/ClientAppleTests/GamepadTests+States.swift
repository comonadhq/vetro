import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension GamepadTests {
    @Test("The tilt steers only on the side, and an upright phone can turn its screen [control:client-gamepad-upright]")
    func tiltWaitsForTheSide() async throws {
        let wide = CGSize(width: 874, height: 402)
        for (orientation, mask) in [
            (UIInterfaceOrientation.landscapeLeft, UIInterfaceOrientationMask.landscapeLeft),
            (.landscapeRight, .landscapeRight),
            (.portrait, .landscape),
            (.unknown, .landscape)
        ] {
            #expect(OrientationHold.mask(for: orientation, in: wide) == mask)
            #expect(OrientationHold.mask(for: orientation, in: CGSize(width: 402, height: 874)) == nil)
        }
        let (phone, pad) = try await openPad()
        for size in [CGSize(width: 402, height: 874), wide] {
            try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: size)) { window in
                window.addSubview(pad)
                pad.steersByTilt = true
                let isOnItsSide = size == wide
                #expect(pad.isTiltOn == isOnItsSide)
                #expect((OrientationHold.shared.held != nil) == isOnItsSide)
                pad.removeFromSuperview()
                #expect(!pad.isTiltOn)
                #expect(OrientationHold.shared.held == nil)
            }
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Another Mac app ends the move of the controls, and its own places stay [control:client-gamepad-other-app]")
    func otherAppEndsTheMove() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        try store.handleIncomingFrontmostApp(app("launcher"))
        store.setGamepadMoving(true)
        pad.isMoving = true
        let finger = SyntheticDirectTouch(location: middle(.a, of: pad))
        pad.touchesBegan([finger], with: nil)
        store.setGamepadSheet(isPresented: true)

        try store.handleIncomingFrontmostApp(app("game"))
        #expect(!store.gamepad.isMoving)
        #expect(!store.gamepad.isSheetPresented)
        #expect(store.showsGamepadControls)
        finger.location.x += 40
        for isMoving in [true, false] {
            pad.isMoving = isMoving
            pad.touchesMoved([finger], with: nil)
        }
        pad.touchesEnded([finger], with: nil)
        #expect(store.gamepad.settings == GamepadSettings())
        #expect(GamepadSettings.load(app: store.frontmostAppBundleID, from: store.productivityConfig.toolbarDefaults)
            == GamepadSettings())
        store.setGamepadMoving(true)
        try store.handleIncomingFrontmostApp(app("game"))
        #expect(store.gamepad.isMoving)
        store.controllerConnected(true)
        store.setGamepadMoving(true)
        #expect(store.showsGamepadControls)
        try store.handleIncomingFrontmostApp(app("launcher"))
        #expect(!store.showsGamepadControls)
    }

    @Test("App Lock and a new page close the settings of the gamepad too [control:client-gamepad-sheet]")
    func otherPagesCloseTheSettings() async throws {
        let (phone, _) = try await openPad()
        phone.store.setGamepadSheet(isPresented: true)
        let root = WorkspaceRootView(store: phone.store, observesHardwareInput: false)
        root.dismissSheetsExceptPairing(keepsPlanPage: true)
        #expect(!phone.store.gamepad.isSheetPresented)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A block on the Mac, and its end, lift the gamepad on the phone too [control:client-hold-block]")
    func blockLiftsTheGamepad() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let thumb = SyntheticDirectTouch(location: middle(.a, of: pad))
        for reason in [InputBlockReason.passwordField, nil] {
            pad.touchesBegan([thumb], with: nil)
            #expect(store.productivity.gamepadLook.pressed == [.a])
            store.handleIncomingInputBlock(reason)
            #expect(store.productivity.gamepadLook.pressed.isEmpty)
            #expect(store.productivity.deviceTouches.gamepad.keys.pressed.isEmpty)
            pad.touchesEnded([thumb], with: nil)
        }
        await store.sendQueueTail?.value
        let space = [true, false].map { InputEvent.key(scancode: MacKeycodeMap.space, isDown: $0, modifiers: []) }
        #expect(await inputs(of: phone) == space + space)
    }

    @Test("The start and the end of a reason for one app lift nothing [control:client-hold-one-app]")
    func reasonForOneAppLiftsNothing() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        pad.touchesBegan([SyntheticDirectTouch(location: middle(.a, of: pad))], with: nil)
        for reason in [InputBlockReason.accessibilityMissing, nil] {
            store.handleIncomingInputBlock(reason)
            #expect(store.productivity.gamepadLook.pressed == [.a])
        }
    }

    @Test("The move of the controls ends with the form, and the next form plays [control:client-gamepad-again]")
    func moveEndsWithTheForm() async throws {
        let (phone, pad) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setGamepadMoving(true)
        store.selectScreenTool(.touch)
        #expect(!store.gamepad.isMoving)
        store.openSpeedCard()
        store.setGamepad(isOn: true)
        #expect(!store.gamepad.isMoving)
        #expect(!store.screenState.isSpeedCardOpen)
        let thumb = SyntheticDirectTouch(location: middle(.a, of: pad))
        pad.touchesBegan([thumb], with: nil)
        pad.touchesEnded([thumb], with: nil)
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [
            .key(scancode: MacKeycodeMap.space, isDown: true, modifiers: []),
            .key(scancode: MacKeycodeMap.space, isDown: false, modifiers: [])
        ])
        #expect(store.gamepad.settings.moves.isEmpty)
    }

    @Test("Windows and This Mac open over the form, and a held part waits for its lift [control:client-gamepad-pages]")
    func pagesOpenOverTheForm() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let root = WorkspaceRootView(store: store, observesHardwareInput: false)
        root.selectTool(.mac)
        #expect(store.screenSetup.hasGamepad)
        root.selectTool(.windows)
        #expect(store.screenSetup.hasGamepad)
        #expect(store.displayFocusState.isDisplayFocusSheetPresented)
        store.displayFocusState.isDisplayFocusSheetPresented = false

        store.controllerConnected(true)
        store.useGamepad { $0.controller = GamepadState(buttons: .a) }
        await store.sendQueueTail?.value
        await store.setModalPresented(true)
        await store.setModalPresented(false)
        store.useGamepad { $0.controller = GamepadState(buttons: .a) }
        await store.sendQueueTail?.value
        let press = [true, false].map { InputEvent.key(scancode: MacKeycodeMap.space, isDown: $0, modifiers: []) }
        #expect(await inputs(of: phone) == press)
        store.useGamepad { $0.controller = .neutral }
        store.useGamepad { $0.controller = GamepadState(buttons: .a) }
        store.useGamepad { $0.controller = .neutral }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == press + press)
    }

    @Test("Tracking Speed ends the form, because its card needs the trackpad [control:client-gamepad-speed-card]")
    func trackingSpeedEndsTheForm() async throws {
        let (phone, _) = try await openPad()
        phone.store.openSpeedCard()
        #expect(!phone.store.screenSetup.hasGamepad)
        #expect(phone.store.screenState.isSpeedCardOpen)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A controller that connects during a block gets its offer after it [control:client-gamepad-late-offer]")
    func lateControllerGetsItsOffer() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        store.setGamepad(isOn: false)
        try await setInput(false, on: phone)
        var canOfferOnScreen: Bool?
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(
                rootView: OfferProbe(store: store) { canOfferOnScreen = $0 }
            )
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            store.controllerConnected(true)
            #expect(!store.gamepad.offersController)
            try await setInput(true, on: phone)
            try await waitForClientCondition(label: "the offer") { store.gamepad.offersController }

            let frame = Duration.milliseconds(40)
            for reason in [InputBlockReason.screenLocked, .passwordField] {
                try await waitForClientCondition(label: "no block on the screen") { canOfferOnScreen == true }
                try await Task.sleep(for: frame)
                store.endGamepadForSessionEnd()
                store.handleIncomingInputBlock(reason)
                store.controllerConnected(true)
                #expect(!store.gamepad.offersController, "\(reason)")
                try await waitForClientCondition(label: "the block on the screen") { canOfferOnScreen == false }
                try await Task.sleep(for: frame)
                store.handleIncomingInputBlock(nil)
                try await waitForClientCondition(label: "the offer after \(reason)") { store.gamepad.offersController }
                try await Task.sleep(for: frame)
                store.handleIncomingInputBlock(reason)
                #expect(!store.openMessages.contains { $0.id.kind == .controllerOffer }, "\(reason)")
                try await waitForClientCondition(label: "the next block on the screen") { canOfferOnScreen == false }
                try await Task.sleep(for: frame)
                store.handleIncomingInputBlock(nil)
            }
        }

        store.endGamepadForSessionEnd()
        #expect(!store.gamepad.offersController)
        store.controllerConnected(true)
        #expect(store.gamepad.offersController)
        store.controllerConnected(false)
        #expect(!store.gamepad.offersController)
        await store.disconnect(reason: "test complete")
    }

    @Test("After the Mac let go, a part of a controller waits for its own lift [control:client-gamepad-ended]")
    func endedPartWaitsForItsLift() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        store.controllerConnected(true)
        let held = GamepadState(leftStick: GamepadStick(right: 0, up: 1), rightTrigger: 255)
        store.useGamepad { $0.controller = held }
        await store.sendQueueTail?.value
        #expect(store.holdsInputOnTheMac)
        try await phone.transport.enqueueInbound(.control(.device(.letGo)))
        try await waitForClientCondition(label: "the end of the hold") { !store.holdsInputOnTheMac }
        await store.sendQueueTail?.value
        let sentBefore = await inputs(of: phone).count
        store.useGamepad {
            $0.controller = GamepadState(leftStick: GamepadStick(right: 0, up: 0.9), rightTrigger: 250)
        }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone).count == sentBefore)
        store.useGamepad { $0.controller = .neutral }
        store.useGamepad { $0.controller = held }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone).count == sentBefore + 2)
        await store.disconnect(reason: "test complete")
    }

    func setInput(_ isEnabled: Bool, on phone: DisplayFocusClientFixture) async throws {
        try await phone.transport.enqueueInbound(.control(.setInputEnabled(isEnabled)))
        try await waitForClientCondition(label: "the input") { phone.store.isEffectiveInputEnabled == isEnabled }
    }
}

private struct OfferProbe: View {
    let store: WorkspaceStore
    let onChange: (Bool) -> Void

    var body: some View {
        Color.clear
            .modifier(ControllerObserverModifier(store: store, isObserving: false))
            .onChange(of: store.canOfferController, initial: true) { onChange($1) }
    }
}
