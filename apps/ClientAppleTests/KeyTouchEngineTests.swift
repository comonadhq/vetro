import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Keys under the fingers")
struct KeyTouchEngineTests {
    private static let letterA = key("a")
    private static let letterB = key("b")
    private static let command = key("modifier-8-left")
    private static let function = key("fn")
    private static let delete = key("delete")
    private static let escape = key("esc")
    private static let space = key("space")

    private static func key(_ id: String) -> MacKeyboardView.Key {
        MacKeyboardView.layout(.block, layer: .base)
            .flatMap(\.rows).flatMap(\.self)
            .first { $0.id == id } ?? MacKeyboardView.Key(role: .function)
    }

    private func down(
        _ key: MacKeyboardView.Key,
        id: Int,
        in engine: inout KeyTouchEngine,
        at time: TimeInterval = 0,
        hold: ToolbarHoldAction = .none,
        isLatched: Bool = false,
        isMouseButton: Bool = false
    ) -> [KeyTouchEngine.Effect] {
        engine.began(
            id: id,
            key: key,
            context: KeyTouchEngine.Context(holdAction: hold, isLatched: isLatched, isMouseButton: isMouseButton),
            at: time
        )
    }

    private func lift(
        _ id: Int,
        in engine: inout KeyTouchEngine,
        at time: TimeInterval = 0.1,
        isOnKey: Bool = true,
        didUsePointer: Bool = false
    ) -> [KeyTouchEngine.Effect] {
        engine.ended(id: id, isOnKey: isOnKey, didUsePointer: didUsePointer, at: time)
    }

    @Test("A letter goes out when the finger lifts on it, and a finger that slides away types nothing")
    func letterTypesOnLift() {
        var engine = KeyTouchEngine()
        #expect(down(Self.letterA, id: 1, in: &engine).isEmpty)
        #expect(engine.pressedKeyIDs == ["a"])
        #expect(lift(1, in: &engine) == [.press(Self.letterA.role)])
        #expect(engine.pressedKeyIDs.isEmpty)
        _ = down(Self.letterA, id: 2, in: &engine)
        #expect(lift(2, in: &engine, isOnKey: false).isEmpty)
    }

    @Test("Two fast thumbs keep the order of the letters [control:keyboard-letter-order]")
    func secondLetterSendsTheFirst() {
        var engine = KeyTouchEngine()
        _ = down(Self.letterA, id: 1, in: &engine)
        #expect(down(Self.letterB, id: 2, in: &engine) == [.press(Self.letterA.role)])
        #expect(lift(2, in: &engine) == [.press(Self.letterB.role)])
        #expect(lift(1, in: &engine).isEmpty)
    }

    @Test("Delete repeats while the finger stays on it [control:keyboard-key-repeat]")
    func deleteRepeats() {
        var engine = KeyTouchEngine()
        let press = [KeyTouchEngine.Effect.press(Self.delete.role)]
        let again = [KeyTouchEngine.Effect.repeatPress(Self.delete.role)]
        #expect(down(Self.delete, id: 1, in: &engine, at: 10) == press)
        #expect(engine.advance(to: 10.39).isEmpty)
        #expect(engine.advance(to: 10.4) == again)
        #expect(engine.advance(to: 10.45).isEmpty)
        #expect(engine.advance(to: 10.461) == again)
        #expect(lift(1, in: &engine).isEmpty)
        #expect(engine.nextDeadline == nil)
    }

    @Test("A modifier under one thumb holds for the other thumb, also when it lifts first [control:keyboard-chord]")
    func modifierHoldsForTheOtherThumb() {
        for modifierLiftsFirst in [true, false] {
            var engine = KeyTouchEngine()
            let hold = ToolbarHoldAction.modifier(.command)
            #expect(down(Self.command, id: 1, in: &engine, at: 0, hold: hold) == [.hold(hold)])
            #expect(down(Self.letterA, id: 2, in: &engine, at: 0.05).isEmpty)
            if modifierLiftsFirst {
                #expect(lift(1, in: &engine) == [.press(Self.letterA.role), .release(.command)])
                #expect(lift(2, in: &engine).isEmpty)
            } else {
                #expect(lift(2, in: &engine) == [.press(Self.letterA.role)])
                #expect(lift(1, in: &engine) == [.release(.command)])
            }
        }
    }

    @Test("A short modifier tap latches it, a second tap frees it, and a hold or a click does not latch it")
    func modifierTapAndHold() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.command)
        _ = down(Self.command, id: 1, in: &engine, at: 0, hold: hold)
        #expect(lift(1, in: &engine) == [.release(.command), .press(Self.command.role)])
        _ = down(Self.command, id: 2, in: &engine, at: 1, hold: hold, isLatched: true)
        #expect(lift(2, in: &engine, at: 1.1) == [.release(.command)])
        _ = down(Self.command, id: 3, in: &engine, at: 2, hold: hold)
        #expect(lift(3, in: &engine, at: 2.3) == [.release(.command)])
        _ = down(Self.command, id: 4, in: &engine, at: 3, hold: hold)
        #expect(lift(4, in: &engine, at: 3.1, didUsePointer: true) == [.release(.command)])
    }

    @Test("A second tap frees Command also when its hold action is Shift [control:keyboard-modifier-frees]")
    func secondTapFreesAModifierWithAnotherHoldAction() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.shift)
        for isLatched in [false, true] {
            #expect(down(Self.command, id: 1, in: &engine, hold: hold, isLatched: isLatched) == [.hold(hold)])
            #expect(lift(1, in: &engine) == [.release(.shift), .press(Self.command.role)])
        }
    }

    @Test("Two keys that hold one modifier release it when the last finger lifts")
    func sharedModifierReleasesOnce() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.command)
        #expect(down(Self.command, id: 1, in: &engine, at: 0, hold: hold) == [.hold(hold)])
        _ = down(Self.escape, id: 2, in: &engine, at: 0.4, hold: hold)
        #expect(engine.advance(to: 0.7).isEmpty)
        #expect(lift(1, in: &engine).isEmpty)
        #expect(lift(2, in: &engine) == [.release(.command)])
    }

    @Test("Esc that holds Control can lift a moment before the letter [control:keyboard-chord-hold-action]")
    func heldControlOnEscapeKeepsTheChord() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.control)
        _ = down(Self.escape, id: 1, in: &engine, hold: hold)
        #expect(engine.advance(to: 0.28) == [.hold(hold)])
        #expect(down(Self.letterA, id: 2, in: &engine, at: 0.4).isEmpty)
        #expect(lift(1, in: &engine, at: 0.5) == [.press(Self.letterA.role), .release(.control)])
        #expect(lift(2, in: &engine, at: 0.55).isEmpty)
    }

    @Test("A key with its own hold action runs the action one time, and a tap types the key")
    func customHoldAction() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.systemAction(.spotlight)
        _ = down(Self.escape, id: 1, in: &engine, at: 0, hold: hold)
        #expect(engine.advance(to: 0.28) == [.hold(hold)])
        #expect(engine.advance(to: 0.9).isEmpty)
        #expect(lift(1, in: &engine).isEmpty)
        _ = down(Self.escape, id: 2, in: &engine, at: 2, hold: hold)
        #expect(lift(2, in: &engine) == [.press(Self.escape.role)])
    }

    @Test(
        "fn changes the keys for one key after a tap, and for each key during a hold [control:keyboard-fn-tap-and-hold]"
    )
    func functionLayer() {
        var engine = KeyTouchEngine()
        _ = down(Self.function, id: 1, in: &engine)
        #expect(engine.layer == .function)
        _ = lift(1, in: &engine)
        #expect(engine.layer == .function)
        _ = down(Self.command, id: 2, in: &engine)
        _ = lift(2, in: &engine)
        #expect(engine.layer == .function)
        _ = down(Self.letterA, id: 3, in: &engine)
        _ = lift(3, in: &engine)
        #expect(engine.layer == .base)

        _ = down(Self.function, id: 4, in: &engine)
        for id in [5, 6] {
            _ = down(Self.letterA, id: id, in: &engine)
            #expect(lift(id, in: &engine) == [.press(Self.letterA.role)])
            #expect(engine.layer == .function)
        }
        _ = lift(4, in: &engine)
        #expect(engine.layer == .base)
    }

    @Test("A long look at the fn keys leaves the letters in place after the finger lifts [control:keyboard-fn-look]")
    func longHoldOnFunctionDoesNotLatch() {
        var engine = KeyTouchEngine()
        _ = down(Self.function, id: 1, in: &engine)
        #expect(engine.layer == .function)
        #expect(lift(1, in: &engine, at: 2).isEmpty)
        #expect(engine.layer == .base)
    }

    @Test("A slow press on fn closes the fn keys that a tap or a lock opened [control:keyboard-fn-slow-close]")
    func slowPressClosesFunction() {
        for isLocked in [true, false] {
            var engine = KeyTouchEngine()
            if isLocked {
                engine.toggleFunctionLock()
            } else {
                _ = down(Self.function, id: 1, in: &engine)
                _ = lift(1, in: &engine)
            }
            #expect(engine.layer == .function)
            _ = down(Self.function, id: 2, in: &engine, at: 1)
            #expect(lift(2, in: &engine, at: 1.35).isEmpty)
            #expect(engine.layer == .base)
        }
    }

    @Test("A hold action uses up a tapped fn, and a held modifier does not [control:keyboard-fn-hold-action]")
    func holdActionUsesUpFunction() {
        for (hold, layer) in [
            (ToolbarHoldAction.shortcut(.copy), MacKeyboardView.Layer.base),
            (.modifier(.control), .function)
        ] {
            var engine = KeyTouchEngine()
            _ = down(Self.function, id: 1, in: &engine)
            _ = lift(1, in: &engine)
            _ = down(Self.escape, id: 2, in: &engine, at: 1, hold: hold)
            #expect(engine.advance(to: 1.3) == [.hold(hold)])
            #expect(engine.layer == layer)
        }
    }

    @Test("An assistive tool locks the fn layer, and a tap on fn closes it [control:keyboard-fn-lock]")
    func assistiveToolLocksTheLayer() {
        var engine = KeyTouchEngine()
        engine.toggleFunctionLock()
        for id in [1, 2] {
            _ = down(Self.letterA, id: id, in: &engine)
            _ = lift(id, in: &engine)
            #expect(engine.layer == .function)
        }
        _ = down(Self.function, id: 3, in: &engine)
        _ = lift(3, in: &engine)
        #expect(engine.layer == .base)
    }

    @Test("A second Space during a drag does nothing")
    func secondSpaceDoesNotEndTheDrag() {
        var engine = KeyTouchEngine()
        let right = MacKeyboardView.Key(role: Self.space.role, idSuffix: "-right")
        #expect(down(Self.space, id: 1, in: &engine, isMouseButton: true) == [.mouseButton(isDown: true)])
        #expect(down(right, id: 2, in: &engine, isMouseButton: true).isEmpty)
        #expect(lift(2, in: &engine).isEmpty)
        #expect(lift(1, in: &engine) == [.mouseButton(isDown: false)])
    }

    @Test("Space holds the mouse button while the finger is down, and it types nothing [control:keyboard-space-button]")
    func spaceIsTheMouseButton() {
        var engine = KeyTouchEngine()
        #expect(down(Self.space, id: 1, in: &engine, isMouseButton: true) == [.mouseButton(isDown: true)])
        #expect(engine.advance(to: 5).isEmpty)
        #expect(lift(1, in: &engine, isOnKey: false) == [.mouseButton(isDown: false)])
        _ = down(Self.space, id: 2, in: &engine)
        #expect(lift(2, in: &engine) == [.press(Self.space.role)])
    }

    @Test("A cancel releases the mouse button and each held modifier, and types nothing [control:keyboard-cancel]")
    func cancelReleasesEverything() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.command)
        _ = down(Self.command, id: 1, in: &engine, at: 0, hold: hold)
        _ = engine.advance(to: 0.3)
        _ = down(Self.space, id: 2, in: &engine, isMouseButton: true)
        _ = down(Self.letterA, id: 3, in: &engine)
        #expect(engine.cancelAll() == [.mouseButton(isDown: false), .release(.command)])
        #expect(engine.pressedKeyIDs.isEmpty)
        #expect(engine.nextDeadline == nil)
        #expect(lift(3, in: &engine).isEmpty)
    }
}
