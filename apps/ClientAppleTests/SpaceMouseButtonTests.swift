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
        let plan: KeyboardPlan

        func key(_ id: String) -> SyntheticDirectTouch {
            let frame = plan.keys.first { $0.id == id }?.frame ?? .zero
            return SyntheticDirectTouch(location: CGPoint(x: frame.midX, y: frame.midY))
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
        let plan = KeyboardPlan(
            placement: KeyboardPlacement(
                arrangement: .block,
                panels: [CGRect(x: 0, y: 0, width: 402, height: 360)],
                bottomInset: 34
            ),
            layer: .base,
            toolbar: .default
        )
        let keyboard = KeyboardTouchUIView(controller: KeyboardTouchController(store: store), plan: plan)
        keyboard.frame = CGRect(x: 0, y: 0, width: 402, height: 360)
        return Rig(store: store, transport: transport, trackpad: trackpad, keyboard: keyboard, plan: plan)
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
        let tapSpace = {
            let space = rig.key("space")
            rig.keyboard.touchesBegan([space], with: nil)
            rig.keyboard.touchesEnded([space], with: nil)
        }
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

    @Test("Command and then Space make a Command click [control:space-with-modifier]")
    func modifierAppliesToTheSpaceClick() async throws {
        let rig = try await makeRig()
        defer { Task { await rig.store.disconnect(reason: "test complete") } }
        let command = rig.key("modifier-8-left")
        rig.keyboard.touchesBegan([command], with: nil)
        rig.keyboard.touchesEnded([command], with: nil)
        let thumb = SyntheticDirectTouch(location: CGPoint(x: 100, y: 100))
        rig.trackpad.touchesBegan([thumb], with: SyntheticTouchEvent(at: 1))
        rig.move(thumb, to: 120, at: 1.1)
        let space = rig.key("space")
        rig.keyboard.touchesBegan([space], with: nil)
        rig.keyboard.touchesEnded([space], with: nil)

        let events = await rig.sent().dropFirst()
        #expect(events.first == .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]))
        #expect(events.last == .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: []))
        #expect(events.count == 4)
    }
}
