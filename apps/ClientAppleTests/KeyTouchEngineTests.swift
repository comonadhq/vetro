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
        isMouseButton: Bool = false
    ) -> [KeyTouchEngine.Effect] {
        engine.began(id: id, key: key, holdAction: hold, isMouseButton: isMouseButton, at: time)
    }

    @Test("A letter goes out when the finger lifts on it, and a finger that slides away types nothing")
    func letterTypesOnLift() {
        var engine = KeyTouchEngine()
        #expect(down(Self.letterA, id: 1, in: &engine).isEmpty)
        #expect(engine.pressedKeyIDs == ["a"])
        #expect(engine.ended(id: 1, isOnKey: true) == [.press(Self.letterA.role)])
        #expect(engine.pressedKeyIDs.isEmpty)
        _ = down(Self.letterA, id: 2, in: &engine)
        #expect(engine.ended(id: 2, isOnKey: false).isEmpty)
    }

    @Test("Two fast thumbs keep the order of the letters [control:keyboard-letter-order]")
    func secondLetterSendsTheFirst() {
        var engine = KeyTouchEngine()
        _ = down(Self.letterA, id: 1, in: &engine)
        #expect(down(Self.letterB, id: 2, in: &engine) == [.press(Self.letterA.role)])
        #expect(engine.ended(id: 2, isOnKey: true) == [.press(Self.letterB.role)])
        #expect(engine.ended(id: 1, isOnKey: true).isEmpty)
    }

    @Test("Delete repeats while the finger stays on it [control:keyboard-key-repeat]")
    func deleteRepeats() {
        var engine = KeyTouchEngine()
        let press = [KeyTouchEngine.Effect.press(Self.delete.role)]
        #expect(down(Self.delete, id: 1, in: &engine, at: 10) == press)
        #expect(engine.advance(to: 10.39).isEmpty)
        #expect(engine.advance(to: 10.4) == press)
        #expect(engine.advance(to: 10.45).isEmpty)
        #expect(engine.advance(to: 10.461) == press)
        #expect(engine.ended(id: 1, isOnKey: true).isEmpty)
        #expect(engine.nextDeadline == nil)
    }

    @Test(
        "A modifier under one thumb holds for the key under the other thumb, also with no wait [control:keyboard-chord]"
    )
    func modifierHoldsForTheOtherThumb() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.command)
        #expect(down(Self.command, id: 1, in: &engine, at: 0, hold: hold).isEmpty)
        #expect(down(Self.letterA, id: 2, in: &engine, at: 0.05) == [.hold(hold)])
        #expect(engine.ended(id: 2, isOnKey: true) == [.press(Self.letterA.role)])
        #expect(engine.ended(id: 1, isOnKey: true) == [.release(.command)])
    }

    @Test("A modifier tap latches it, and a hold sends the real key down and up")
    func modifierTapAndHold() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.command)
        _ = down(Self.command, id: 1, in: &engine, at: 0, hold: hold)
        #expect(engine.ended(id: 1, isOnKey: true) == [.press(Self.command.role)])
        _ = down(Self.command, id: 2, in: &engine, at: 1, hold: hold)
        #expect(engine.advance(to: 1.27).isEmpty)
        #expect(engine.advance(to: 1.28) == [.hold(hold)])
        #expect(engine.ended(id: 2, isOnKey: false) == [.release(.command)])
    }

    @Test("Two keys that hold one modifier release it when the last finger lifts")
    func sharedModifierReleasesOnce() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.modifier(.command)
        _ = down(Self.command, id: 1, in: &engine, at: 0, hold: hold)
        #expect(engine.advance(to: 0.3) == [.hold(hold)])
        _ = down(Self.escape, id: 2, in: &engine, at: 0.4, hold: hold)
        #expect(engine.advance(to: 0.7).isEmpty)
        #expect(engine.ended(id: 1, isOnKey: true).isEmpty)
        #expect(engine.ended(id: 2, isOnKey: true) == [.release(.command)])
    }

    @Test("A key with its own hold action runs the action one time, and a tap types the key")
    func customHoldAction() {
        var engine = KeyTouchEngine()
        let hold = ToolbarHoldAction.systemAction(.spotlight)
        _ = down(Self.escape, id: 1, in: &engine, at: 0, hold: hold)
        #expect(engine.advance(to: 0.28) == [.hold(hold)])
        #expect(engine.advance(to: 0.9).isEmpty)
        #expect(engine.ended(id: 1, isOnKey: true).isEmpty)
        _ = down(Self.escape, id: 2, in: &engine, at: 2, hold: hold)
        #expect(engine.ended(id: 2, isOnKey: true) == [.press(Self.escape.role)])
    }

    @Test(
        "fn changes the keys for one key after a tap, and for each key during a hold [control:keyboard-fn-tap-and-hold]"
    )
    func functionLayer() {
        var engine = KeyTouchEngine()
        _ = down(Self.function, id: 1, in: &engine)
        #expect(engine.layer == .function)
        _ = engine.ended(id: 1, isOnKey: true)
        #expect(engine.layer == .function)
        _ = down(Self.command, id: 2, in: &engine)
        _ = engine.ended(id: 2, isOnKey: true)
        #expect(engine.layer == .function)
        _ = down(Self.letterA, id: 3, in: &engine)
        _ = engine.ended(id: 3, isOnKey: true)
        #expect(engine.layer == .base)

        _ = down(Self.function, id: 4, in: &engine)
        for id in [5, 6] {
            _ = down(Self.letterA, id: id, in: &engine)
            #expect(engine.ended(id: id, isOnKey: true) == [.press(Self.letterA.role)])
            #expect(engine.layer == .function)
        }
        _ = engine.ended(id: 4, isOnKey: true)
        #expect(engine.layer == .base)
    }

    @Test("Space holds the mouse button while the finger is down, and it types nothing [control:keyboard-space-button]")
    func spaceIsTheMouseButton() {
        var engine = KeyTouchEngine()
        #expect(down(Self.space, id: 1, in: &engine, isMouseButton: true) == [.mouseButton(isDown: true)])
        #expect(engine.advance(to: 5).isEmpty)
        #expect(engine.ended(id: 1, isOnKey: false) == [.mouseButton(isDown: false)])
        _ = down(Self.space, id: 2, in: &engine)
        #expect(engine.ended(id: 2, isOnKey: true) == [.press(Self.space.role)])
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
        #expect(engine.ended(id: 3, isOnKey: true).isEmpty)
    }
}
