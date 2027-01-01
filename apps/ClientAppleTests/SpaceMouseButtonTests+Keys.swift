import CoreGraphics
import CoreProtocol
import Foundation
import QuartzCore
import Testing
@testable import VetroClient

extension SpaceMouseButtonTests {
    @Test("A letter that a finger holds when the tools open still goes to the Mac [control:tools-open-held-key]")
    func heldLetterCompletesBehindTheTools() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let letter = rig.key("a")
        rig.keyboard.touchesBegan([letter], with: nil)
        rig.store.toolFanChanged(isOpen: true)
        rig.keyboard.touchesEnded([letter], with: nil)
        #expect(await rig.sent() == [
            .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: [], names: .usLabel),
            .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [], names: .usLabel)
        ])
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

    @Test("Command and W that land in one touch event are Command-W [control:keyboard-chord-one-event]")
    func chordInOneEvent() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let pairs = (0 ..< 12).map { _ in (command: rig.key("modifier-8-left"), letter: rig.key("w")) }
        for (command, letter) in pairs {
            rig.keyboard.touchesBegan([command, letter], with: nil)
            rig.keyboard.touchesEnded([letter], with: nil)
            rig.keyboard.touchesEnded([command], with: nil)
            #expect(rig.store.keyboardForwarder.effectiveOnScreenModifiers.isEmpty)
        }
        let chord = [down(MacKeycodeMap.command, [.command]), down(MacKeycodeMap.keyW, [.command])]
        #expect(await keyDowns(rig) == Array(repeating: chord, count: 12).flatMap(\.self))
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
        let start = CACurrentMediaTime() - KeyTouchEngine.repeatDelay
        _ = rig.controller.began(id: 1, at: arrow.location, on: rig.placement, at: start)
        let deadline = ContinuousClock.now + .seconds(5)
        while await keyDowns(rig).count < 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        rig.controller.ended(id: 1, isOnKey: true, at: CACurrentMediaTime())
        #expect(await keyDowns(rig)
            .prefix(3) == Array(repeating: down(MacKeycodeMap.rightArrow, [.shift]), count: 3)[...])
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

    @Test("A thumb that lands during a drag does not click after Space lifts [control:space-no-late-click]")
    func thumbFromADragDoesNotClick() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let first = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([first], with: SyntheticTouchEvent(at: 1))
        rig.move(first, to: 120, at: 1.1)
        let space = rig.key("space")
        rig.keyboard.touchesBegan([space], with: nil)
        rig.trackpad.touchesEnded([first], with: SyntheticTouchEvent(at: 1.2))
        let next = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([next], with: SyntheticTouchEvent(at: 1.3))
        rig.keyboard.touchesEnded([space], with: nil)
        rig.trackpad.touchesEnded([next], with: SyntheticTouchEvent(at: 1.4))
        #expect(await rig.sent().filter { isButton($0, isDown: true) }.count == 1)
        #expect(await rig.sent().filter { isButton($0, isDown: false) }.count == 1)
    }

    @Test("A pinch does not start while Space holds the button [control:space-blocks-pinch]")
    func pinchDoesNotEndTheDrag() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: true)
        picture.frame = CGRect(x: 0, y: 0, width: 402, height: 251)
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        rig.keyboard.touchesBegan([rig.key("space")], with: nil)
        rig.trackpad.handleContentPinch(state: .began, scale: 1.2)
        picture.handlePinch(state: .began, scale: 1.2, location: CGPoint(x: 200, y: 100), touchCount: 2)
        #expect(rig.store.trackpadEngine.isKeyHoldingButton)
        #expect(await !rig.sent().contains { isButton($0, isDown: false) })
    }

    @Test("The picture stays up during a pinch in Touch, until each finger lifts")
    func pictureStaysDuringAPinch() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        rig.store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: true))
        rig.store.screenState.pictureReturnDelay = .zero
        let picture = IndirectPointerCaptureUIView(store: rig.store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        rig.tap(rig.key("a"))
        let fingers = [300, 420].map { SyntheticDirectTouch(location: CGPoint(x: $0, y: 100)) }
        picture.touchesBegan(Set(fingers), with: SyntheticTouchEvent(at: 1))
        picture.handlePinch(state: .began, scale: 1.2, location: CGPoint(x: 360, y: 100), touchCount: 2)
        picture.touchesEnded([fingers[0]], with: SyntheticTouchEvent(at: 1.2))
        await rig.store.screenState.pictureReturn?.value
        #expect(rig.store.screenState.typingView == .touchedAfterTyping)
        picture.touchesEnded([fingers[1]], with: SyntheticTouchEvent(at: 2))
        await rig.store.screenState.pictureReturn?.value
        #expect(rig.store.screenState.typingView == .idle)
    }
}
