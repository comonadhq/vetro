import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension KeyboardToolbarTests {
    @MainActor
    @Test("A tapped Command holds for the next click, and then it is free [control:tapped-modifier-click]")
    func tappedModifierHoldsForOneClick() async throws {
        let (store, transport) = try await makeStore()
        store.toggleOnScreenModifier(.command)
        await store.enqueueTrackpadOutput(click())?.value
        await store.enqueueTrackpadOutput(click())?.value

        #expect(await transport.sentInputEvents == [
            .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
            button(isDown: true),
            button(isDown: false),
            .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: []),
            button(isDown: true),
            button(isDown: false)
        ])
        #expect(store.keyboardForwarder.effectiveOnScreenModifiers.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @MainActor
    @Test("A tapped Option holds for a full drag, and View-Only releases it [control:tapped-modifier-drag]")
    func tappedModifierHoldsForOneDrag() async throws {
        let (store, transport) = try await makeStore()
        store.toggleOnScreenModifier(.option)
        let move = InputEvent.pointerMove(normalizedX: 0.6, normalizedY: 0.5)
        await store.enqueueTrackpadOutput(TrackpadGestureOutput(events: [button(isDown: true), move], haptic: nil))?
            .value
        #expect(store.keyboardForwarder.effectiveOnScreenModifiers == [.option])
        await store.releaseHeldInputsForHostViewOnly()

        #expect(await transport.sentInputEvents == [
            .key(scancode: MacKeycodeMap.option, isDown: true, modifiers: [.option]),
            button(isDown: true),
            move,
            .key(scancode: MacKeycodeMap.option, isDown: false, modifiers: [])
        ])
        #expect(store.keyboardForwarder.effectiveOnScreenModifiers.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A key that repeats keeps its own modifiers when another key goes down [control:keyboard-repeat-own-modifiers]"
    )
    func repeatKeepsItsOwnModifiers() {
        let sent = { (events: [InputEvent]) -> KeyModifiers? in
            if case let .key(_, isDown: true, modifiers) = events.first { modifiers } else { nil }
        }
        var forwarder = PhysicalKeyboardForwarder()
        _ = forwarder.tapOnScreenKey(scancode: MacKeycodeMap.deleteBackward)
        forwarder.toggleOnScreenModifier(.option)
        #expect(sent(forwarder.tapOnScreenKey(scancode: MacKeycodeMap.keyA)) == [.option])
        #expect(sent(forwarder.tapOnScreenKey(scancode: MacKeycodeMap.deleteBackward, isRepeat: true))?.isEmpty == true)

        forwarder.toggleOnScreenModifier(.shift)
        _ = forwarder.tapOnScreenKey(scancode: MacKeycodeMap.rightArrow)
        _ = forwarder.tapOnScreenKey(scancode: MacKeycodeMap.keyA)
        #expect(sent(forwarder.tapOnScreenKey(scancode: MacKeycodeMap.rightArrow, isRepeat: true)) == [.shift])

        forwarder.toggleOnScreenModifier(.command)
        _ = forwarder.tapOnScreenKey(scancode: MacKeycodeMap.rightArrow, isRepeat: true)
        #expect(sent(forwarder.tapOnScreenKey(scancode: MacKeycodeMap.keyA)) == [.command])
    }

    @Test("Delete repeats with no Command while the other thumb is on Command [control:keyboard-repeat-late-modifier]")
    func repeatIgnoresAModifierThatLandsLater() {
        let delete = MacKeycodeMap.deleteBackward
        var forwarder = PhysicalKeyboardForwarder()
        _ = forwarder.tapOnScreenKey(scancode: delete)
        _ = forwarder.beginHeldOnScreenModifier(.command)
        #expect(forwarder.tapOnScreenKey(scancode: delete, isRepeat: true) == [
            .key(scancode: delete, isDown: true, modifiers: []),
            .key(scancode: delete, isDown: false, modifiers: [.command])
        ])
        #expect(forwarder.tapOnScreenKey(scancode: delete) == [
            .key(scancode: delete, isDown: true, modifiers: [.command]),
            .key(scancode: delete, isDown: false, modifiers: [.command])
        ])
        _ = forwarder.endHeldOnScreenModifier(.command)
        #expect(forwarder.tapOnScreenKey(scancode: delete, isRepeat: true) == [
            .key(scancode: delete, isDown: true, modifiers: []),
            .key(scancode: delete, isDown: false, modifiers: [])
        ])
    }

    @Test("A finger on Option and a drag with a tapped Option do not release each other [control:modifier-holders]")
    func dragAndFingerHoldOneModifier() {
        let up = InputEvent.key(scancode: MacKeycodeMap.option, isDown: false, modifiers: [])
        var forwarder = PhysicalKeyboardForwarder()
        forwarder.toggleOnScreenModifier(.option)
        _ = forwarder.applyingTappedModifiers(to: [button(isDown: true)])
        #expect(forwarder.beginHeldOnScreenModifier(.option).isEmpty)
        #expect(forwarder.endHeldOnScreenModifier(.option).isEmpty)
        #expect(forwarder.applyingTappedModifiers(to: [button(isDown: false)]) == [button(isDown: false), up])

        forwarder.toggleOnScreenModifier(.option)
        _ = forwarder.applyingTappedModifiers(to: [button(isDown: true)])
        _ = forwarder.beginHeldOnScreenModifier(.option)
        #expect(forwarder.applyingTappedModifiers(to: [button(isDown: false)]) == [button(isDown: false)])
        #expect(forwarder.endHeldOnScreenModifier(.option) == [up])
    }

    @Test("A right click during a left drag does not release the Option of the drag [control:modifier-own-button]")
    func eachButtonHoldsItsOwnModifier() {
        let command = MacKeycodeMap.command
        let option = MacKeycodeMap.option
        var forwarder = PhysicalKeyboardForwarder()
        forwarder.toggleOnScreenModifier(.option)
        _ = forwarder.applyingTappedModifiers(to: [button(isDown: true)])
        forwarder.toggleOnScreenModifier(.command)

        #expect(forwarder
            .applyingTappedModifiers(to: [button(.right, isDown: true), button(.right, isDown: false)]) == [
                .key(scancode: command, isDown: true, modifiers: [.option, .command]),
                button(.right, isDown: true),
                button(.right, isDown: false),
                .key(scancode: command, isDown: false, modifiers: [.option])
            ])
        #expect(forwarder.applyingTappedModifiers(to: [button(isDown: false)]) == [
            button(isDown: false),
            .key(scancode: option, isDown: false, modifiers: [])
        ])
    }

    @MainActor
    private func makeStore() async throws -> (WorkspaceStore, GatedOrderTransport) {
        let suiteName = "vetro.test.toolbar.pointer.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let fixture = try await makeConnectedToolbarStore(defaults: defaults)
        return (fixture.store, fixture.transport)
    }

    private func button(_ button: MouseButton = .left, isDown: Bool) -> InputEvent {
        .pointerButton(button: button, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5)
    }

    private func click() -> TrackpadGestureOutput {
        TrackpadGestureOutput(events: [button(isDown: true), button(isDown: false)], haptic: nil)
    }
}
