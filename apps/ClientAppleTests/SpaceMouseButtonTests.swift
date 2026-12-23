import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Space is the mouse button for the other thumb", .serialized, .timeLimit(.minutes(1)))
struct SpaceMouseButtonTests {
    @MainActor
    private struct Rig {
        let store: WorkspaceStore
        let transport: GatedOrderTransport
        let trackpad: TrackpadControlUIView
        let keyboard: KeyboardTouchUIView
        let placement: KeyboardPlacement

        func key(_ id: String, layer: MacKeyboardView.Layer = .base) -> SyntheticDirectTouch {
            let plan = KeyboardPlan(placement: placement, layer: layer, toolbar: .default)
            let frame = plan.keys.first { $0.id == id }?.frame ?? .zero
            return SyntheticDirectTouch(location: CGPoint(x: frame.midX, y: frame.midY))
        }

        func tap(_ touch: SyntheticDirectTouch) {
            keyboard.touchesBegan([touch], with: nil)
            keyboard.touchesEnded([touch], with: nil)
        }

        func sent() async -> [InputEvent] {
            await store.sendQueueTail?.value
            return await transport.sentInputEvents
        }

        func move(_ finger: SyntheticDirectTouch, to x: CGFloat, at time: TimeInterval) {
            finger.location.x = x
            trackpad.touchesMoved([finger], with: SyntheticTouchEvent(at: time))
        }
    }

    private func makeRig() async throws -> Rig {
        let (store, transport) = try await FullScreenTrackpadModeTests().makeConnectedStore()
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true))
        let trackpad = TrackpadControlUIView(store: store)
        trackpad.frame = CGRect(x: 0, y: 0, width: 402, height: 201)
        let placement = KeyboardPlacement(
            arrangement: .block,
            panels: [CGRect(x: 0, y: 0, width: 402, height: 360)],
            bottomInset: 34
        )
        let controller = KeyboardTouchController(store: store)
        let keyboard = KeyboardTouchUIView(controller: controller, placement: placement)
        keyboard.frame = CGRect(x: 0, y: 0, width: 402, height: 360)
        return Rig(store: store, transport: transport, trackpad: trackpad, keyboard: keyboard, placement: placement)
    }

    private func isButton(_ event: InputEvent, isDown: Bool) -> Bool {
        if case .pointerButton(.left, isDown, _, _) = event {
            return true
        }
        return false
    }

    @Test("One thumb moves the pointer, and Space clicks, drags and lets go [control:space-click-and-drag]")
    func spaceClicksAndDrags() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        #expect(!rig.store.isSpaceTheMouseButton)
        rig.move(thumb, to: 120, at: 1.1)
        #expect(rig.store.isSpaceTheMouseButton)

        let space = rig.key("space")
        rig.keyboard.touchesBegan([space], with: nil)
        rig.move(thumb, to: 150, at: 1.2)
        rig.trackpad.touchesEnded([thumb], with: SyntheticTouchEvent(at: 1.3))
        let next = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([next], with: SyntheticTouchEvent(at: 1.4))
        rig.trackpad.touchesEnded([next], with: SyntheticTouchEvent(at: 1.45))
        #expect(rig.store.isSpaceTheMouseButton)
        rig.keyboard.touchesEnded([space], with: nil)
        #expect(!rig.store.isSpaceTheMouseButton)

        let events = await rig.sent()
        try #require(events.count == 4)
        #expect(isButton(events[1], isDown: true))
        #expect(isButton(events[3], isDown: false))
        #expect(!events.contains { if case .key = $0 { true } else { false } })
    }

    @Test("Space types a space with no moving finger, with two fingers and after a letter [control:space-types-else]")
    func spaceTypesInEachOtherCase() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let tapSpace = { rig.tap(rig.key("space")) }
        tapSpace()

        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        tapSpace()
        rig.move(thumb, to: 120, at: 1.1)
        let letter = rig.key("a")
        rig.keyboard.touchesBegan([letter], with: nil)
        rig.keyboard.touchesEnded([letter], with: nil)
        #expect(!rig.store.isSpaceTheMouseButton)
        tapSpace()

        let second = SyntheticDirectTouch(location: CGPoint(x: 200, y: 100))
        rig.trackpad.touchesBegan([second], with: SyntheticTouchEvent(at: 1.2))
        tapSpace()

        let spaces = await rig.sent().filter { $0 == .key(scancode: MacKeycodeMap.space, isDown: true, modifiers: []) }
        #expect(spaces.count == 4)
        #expect(await !rig.sent().contains { isButton($0, isDown: true) })
    }

    @Test(
        "A held Space lets go of the button when the screen or the Session changes [control:space-button-release]",
        arguments: ["keyboard closes", "model changes", "view changes", "View-Only starts", "focus is lost"]
    )
    func heldSpaceIsAlwaysReleased(change: String) async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        rig.keyboard.touchesBegan([rig.key("space")], with: nil)
        #expect(await rig.sent().last.map { isButton($0, isDown: true) } == true)

        switch change {
        case "keyboard closes": rig.store.selectScreenTool(.keyboard)
        case "model changes": rig.store.selectScreenTool(.touch)
        case "view changes": rig.store.selectScreenTool(.split)
        case "View-Only starts": await rig.store.releaseHeldInputsForHostViewOnly()
        default: await rig.store.setWorkspaceFocused(false)
        }

        let events = await rig.sent()
        #expect(events.filter { isButton($0, isDown: false) }.count == 1)
        #expect(!rig.store.trackpadEngine.isKeyHoldingButton)
    }

    private func down(_ scancode: UInt16, _ modifiers: KeyModifiers = []) -> InputEvent {
        .key(scancode: scancode, isDown: true, modifiers: modifiers)
    }

    private func keyDowns(_ rig: Rig) async -> [InputEvent] {
        await rig.sent().filter { if case .key(_, isDown: true, _) = $0 { true } else { false } }
    }

    @Test("Command and then Space make a Command click [control:space-with-modifier]")
    func modifierAppliesToTheSpaceClick() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.tap(rig.key("modifier-8-left"))
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        rig.tap(rig.key("space"))

        let events = await rig.sent().suffix(4)
        #expect(events.first == down(MacKeycodeMap.command, [.command]))
        #expect(events.dropFirst().first.map { isButton($0, isDown: true) } == true)
        #expect(events.last == .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: []))
    }

    @Test(
        "A tap right after Command lands is a Command click, and nothing latches [control:modifier-quick-click]"
    )
    func quickClickUnderAModifier() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let command = rig.key("modifier-8-left")
        rig.keyboard.touchesBegan([command], with: nil)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([finger], with: SyntheticTouchEvent(at: 1))
        rig.trackpad.touchesEnded([finger], with: SyntheticTouchEvent(at: 1.05))
        rig.keyboard.touchesEnded([command], with: nil)
        rig.tap(rig.key("w"))

        let events = await rig.sent()
        #expect(events.first == down(MacKeycodeMap.command, [.command]))
        #expect(events.dropFirst().first.map { isButton($0, isDown: true) } == true)
        #expect(events[3] == .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: []))
        #expect(events[4] == down(MacKeycodeMap.keyW))
    }

    @Test("Fast thumbs: fn is for one key, and Space after a letter is a space [control:keyboard-fast-rolls]")
    func rolledKeysUseTheNewState() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.tap(rig.key("fn"))
        let apostrophe = rig.key("'", layer: .function)
        let letterM = rig.key("m")
        rig.keyboard.touchesBegan([apostrophe], with: nil)
        rig.keyboard.touchesBegan([letterM], with: nil)
        rig.keyboard.touchesEnded([apostrophe], with: nil)
        rig.keyboard.touchesEnded([letterM], with: nil)
        #expect(await keyDowns(rig) == [down(0x27), down(0x2E)])

        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        let letterA = rig.key("a")
        let space = rig.key("space")
        rig.keyboard.touchesBegan([letterA], with: nil)
        rig.keyboard.touchesBegan([space], with: nil)
        rig.keyboard.touchesEnded([letterA], with: nil)
        rig.keyboard.touchesEnded([space], with: nil)
        #expect(await keyDowns(rig).suffix(2) == [down(MacKeycodeMap.keyA), down(MacKeycodeMap.space)])
        #expect(await !rig.sent().contains { isButton($0, isDown: true) })
    }

    @Test("A tapped Shift stays on each repeat of an arrow [control:keyboard-repeat-modifier]")
    func repeatKeepsTheTappedModifier() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.store.toggleOnScreenModifier(.shift)
        let arrow = rig.key("right")
        rig.keyboard.touchesBegan([arrow], with: nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while await keyDowns(rig).count < 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        rig.keyboard.touchesEnded([arrow], with: nil)
        #expect(await keyDowns(rig)
            .prefix(3) == Array(repeating: down(MacKeycodeMap.rightArrow, [.shift]), count: 3)[...])
    }

    @Test("A tap on the picture does not drop the thing that Space drags [control:space-owns-the-button]")
    func pictureTapDoesNotEndTheDrag() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.store.applyScreenSetup(ScreenSetup(model: .touch, view: .split, isKeyboardShown: true))
        let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 402, height: 251)
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        let space = rig.key("space")
        rig.keyboard.touchesBegan([space], with: nil)
        let tap = SyntheticDirectTouch(location: CGPoint(x: 50, y: 50))
        picture.touchesBegan([tap], with: SyntheticTouchEvent(at: 1.2))
        picture.touchesEnded([tap], with: SyntheticTouchEvent(at: 1.25))
        #expect(await !rig.sent().contains { isButton($0, isDown: false) })
        rig.keyboard.touchesEnded([space], with: nil)
        #expect(await rig.sent().filter { isButton($0, isDown: false) }.count == 1)
    }

    @Test("An assistive tool types a space also while a finger moves the pointer [control:space-assistive]")
    func assistiveSpaceTypes() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        let plan = KeyboardPlan(placement: rig.placement, layer: .base, toolbar: .default)
        let space = try #require(plan.keys.first { $0.id == "space" }).key
        KeyboardTouchController(store: rig.store).activate(space)
        #expect(await keyDowns(rig) == [down(MacKeycodeMap.space)])
        #expect(await !rig.sent().contains { isButton($0, isDown: true) })
    }

    @Test("A finger from before a model change is not a second finger later [control:pointer-old-finger]")
    func oldFingerDoesNotComeBack() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let old = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([old], with: SyntheticTouchEvent(at: 1))
        rig.move(old, to: 120, at: 1.1)
        rig.store.selectScreenTool(.touch)
        rig.move(old, to: 140, at: 1.2)
        #expect(rig.store.trackpadEngine.activeTouches.isEmpty)
    }

    @Test("The picture stays up while the person types, also right after a tap [control:picture-lift-typing]")
    func typingAfterATapKeepsThePictureUp() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.store.pictureTouched()
        rig.tap(rig.key("a"))
        rig.store.pictureTouchSettled()
        #expect(rig.store.screenState.typingView == .typing)
        rig.store.pictureTouched()
        rig.tap(rig.key("a"))
        rig.store.pictureTouchSettled()
        #expect(rig.store.screenState.typingView == .typing)
        rig.store.pictureTouched()
        rig.store.pictureTouchSettled()
        #expect(rig.store.screenState.typingView == .idle)
    }

    @Test("A system cancel types nothing and leaves no key down")
    func systemCancelTypesNothing() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let command = rig.key("modifier-8-left")
        let letter = rig.key("w")
        rig.keyboard.touchesBegan([command], with: nil)
        rig.keyboard.touchesBegan([letter], with: nil)
        rig.keyboard.touchesCancelled([command, letter], with: nil)
        #expect(await rig.sent() == [
            down(MacKeycodeMap.command, [.command]),
            .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [])
        ])
    }

    @Test("fn can lift a moment before its key, and the key still types [control:keyboard-fn-lifts-first]")
    func functionKeyTypesWhenFnLiftsFirst() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let fn = rig.key("fn")
        let f5 = rig.key("f5", layer: .function)
        rig.keyboard.touchesBegan([fn], with: nil)
        rig.keyboard.touchesBegan([f5], with: nil)
        rig.keyboard.touchesEnded([fn], with: nil)
        rig.keyboard.touchesEnded([f5], with: nil)
        #expect(await keyDowns(rig) == [down(0x60)])
    }
}
