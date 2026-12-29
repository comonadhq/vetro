import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The thumbs on the gamepad")
struct GamepadEngineTests {
    private let layout = GamepadLayout(area: CGRect(x: 62, y: 0, width: 750, height: 381))

    @Test("The left stick starts under the thumb, runs past its ring and follows [control:gamepad-left-stick]")
    func leftStickStartsUnderTheThumb() {
        var engine = GamepadTouchEngine()
        engine.began([finger(1, 200, 200)], in: layout)
        #expect(engine.state == .neutral)
        engine.moved([finger(1, 224, 200)])
        #expect(engine.state == GamepadState(leftStick: GamepadStick(right: 0.5, up: 0)))
        engine.moved([finger(1, 200, 200 - 48 * 1.4)])
        #expect(engine.state == GamepadState(leftStick: GamepadStick(right: 0, up: 1)))
        engine.moved([finger(1, 200, 200 - 48 * 1.5)])
        #expect(engine.state.buttons == .leftStick)
        engine.moved([finger(1, 200, 200 - 48 * 1.35)])
        #expect(engine.state.buttons == .leftStick)
        engine.moved([finger(1, 200, 200 - 48 * 1.25)])
        #expect(engine.state.buttons.isEmpty)
        engine.moved([finger(1, 200, 0)])
        let origin = engine.leftThumb?.origin ?? .zero
        #expect(origin.x == 200)
        #expect(abs(origin.y - 48 * 1.8) < 0.001)
        engine.ended([1])
        #expect(engine.state == .neutral)
        #expect(engine.isIdle)
    }

    @Test("The right stick turns with the thumb, and it goes on turning past its ring [control:gamepad-right-stick]")
    func rightStickTurns() {
        var engine = GamepadTouchEngine()
        engine.began([finger(1, 500, 200)], in: layout)
        engine.moved([finger(1, 510, 190)])
        engine.moved([finger(1, 530, 200)])
        #expect(engine.takeTurn() == CGSize(width: 30, height: 0))
        #expect(engine.takeTurn() == .zero)
        #expect(engine.turnRate == .zero)
        engine.moved([finger(1, 500 + 48 * 1.8, 200)])
        #expect(abs(engine.turnRate.width - 1) < 0.001)
        #expect(engine.turnRate.height == 0)
        #expect(engine.state.rightStick == GamepadStick(right: 1, up: 0))
        engine.ended([1])
        #expect(engine.turnRate == .zero)
    }

    @Test("One thumb aims and fires: a drag from a button turns the camera [control:gamepad-aim]")
    func dragFromAButtonTurns() {
        var engine = GamepadTouchEngine()
        let fire = middle(.rightTrigger)
        engine.began([Finger(id: 1, place: fire)], in: layout)
        #expect(engine.state == GamepadState(rightTrigger: 255))
        engine.moved([finger(1, fire.x - 9, fire.y)])
        #expect(engine.takeTurn() == .zero)
        engine.moved([finger(1, fire.x - 12, fire.y)])
        engine.moved([finger(1, fire.x - 20, fire.y + 4)])
        #expect(engine.takeTurn() == CGSize(width: -8, height: 4))
        #expect(engine.state == GamepadState(rightTrigger: 255))
        #expect(engine.directState.rightStick == GamepadStick(right: -20.0 / 48, up: -4.0 / 48))
        #expect(engine.directState.rightTrigger == 255)

        var left = GamepadTouchEngine()
        let aim = middle(.leftTrigger)
        left.began([Finger(id: 1, place: aim)], in: layout)
        left.moved([finger(1, aim.x + 40, aim.y)])
        left.moved([finger(1, aim.x + 80, aim.y)])
        #expect(left.takeTurn() == .zero)
    }

    @Test("Two thumbs press many controls, and a lift frees only its own [control:gamepad-many]")
    func manyFingersPressTogether() {
        var engine = GamepadTouchEngine()
        let pad = middle(.directions)
        engine.began([Finger(id: 1, place: middle(.a)), Finger(id: 2, place: middle(.leftTrigger))], in: layout)
        engine.began([finger(3, pad.x + 30, pad.y - 30), Finger(id: 4, place: middle(.b))], in: layout)
        #expect(engine.state == GamepadState(leftTrigger: 255, buttons: [.a, .b, .up, .right]))
        engine.moved([finger(3, pad.x - 30, pad.y + 5)])
        #expect(engine.state.buttons == [.a, .b, .left])
        engine.ended([1, 2])
        #expect(engine.state.buttons == [.b, .left])
        engine.cancel()
        #expect(engine.state == .neutral)

        engine.began([finger(5, 200, 200), finger(6, 210, 210), finger(7, 400, 150)], in: layout)
        engine.moved([finger(6, 300, 210), finger(7, 300, 150)])
        #expect(engine.state == .neutral)
        #expect(engine.takeTurn() == .zero)
    }

    @Test("Each part presses at 35 percent and lifts below 25 percent [control:gamepad-keys]")
    func stickPressesKeys() {
        var keys = GamepadKeys()
        let steps: [(GamepadStick, Set<GamepadPart>)] = [
            (GamepadStick(right: 0.34, up: 0), []), (GamepadStick(right: 0.36, up: 0), [.moveRight]),
            (GamepadStick(right: 0.26, up: 0), [.moveRight]), (GamepadStick(right: 0.24, up: 0), []),
            (GamepadStick(right: 0.7, up: 0.7), [.moveRight, .moveUp]),
            (GamepadStick(right: -0.7, up: -0.3), [.moveLeft]), (GamepadStick(right: 0, up: -1), [.moveDown])
        ]
        for (stick, parts) in steps {
            keys.press(GamepadState(leftStick: stick))
            #expect(keys.pressed == parts, "\(stick)")
        }
        keys.press(GamepadState(leftTrigger: 80, rightTrigger: 100, buttons: [.y, .menu, .left]))
        #expect(keys.pressed == [.rightTrigger, .y, .menu, .left])
        keys.press(.neutral)
        #expect(keys.pressed.isEmpty)
        #expect(Set(GamepadKeys.standard.keys) == Set(GamepadPart.allCases))
        #expect(Set(GamepadKeys.standard.values).count == GamepadPart.allCases.count)
    }

    @Test("A turn keeps its fractions, and a slow stick turns slowly [control:gamepad-turn]")
    func turnKeepsItsFractions() {
        var meter = TurnMeter()
        let steps = (0 ..< 5).map { _ in meter.fingerMoved(CGSize(width: 0.25, height: -0.5), speed: 1) }
        #expect(steps == [
            .turn(deltaX: 0, deltaY: -1), .turn(deltaX: 1, deltaY: -1), .turn(deltaX: 0, deltaY: -1),
            .turn(deltaX: 1, deltaY: -1), .turn(deltaX: 0, deltaY: -1)
        ])
        var held = TurnMeter()
        #expect(held.stickHeld(CGSize(width: 1, height: 0), for: 0.5, speed: 1) == .turn(deltaX: 700, deltaY: 0))
        #expect(held.stickHeld(CGSize(width: 0, height: 0.5), for: 0.5, speed: 2) == .turn(deltaX: 0, deltaY: 350))
        #expect(held.stickHeld(.zero, for: 1, speed: 1) == nil)
    }

    @Test("A turn of the phone steers, also when it lies almost flat [control:gamepad-tilt]")
    func phoneSteers() {
        func turned(_ degrees: Double, lean: Double) -> Double {
            let angle = degrees * .pi / 180
            let upright = cos(lean * .pi / 180)
            return TiltSteering.share(gravityX: sin(angle) * upright, gravityY: -cos(angle) * upright)
        }
        for lean in [0.0, 40] {
            #expect(turned(0, lean: lean) == 0)
            #expect(turned(2, lean: lean) == 0)
            #expect(abs(turned(19, lean: lean) - 0.5) < 0.001)
            #expect(turned(35, lean: lean) == 1)
            #expect(turned(-60, lean: lean) == -1)
        }
        #expect(TiltSteering.share(gravityX: 0.02, gravityY: 0) < 0.05)
        let joined = GamepadState.joined([
            GamepadState(leftStick: GamepadStick(right: 0, up: 1), rightTrigger: 9, buttons: .a),
            GamepadState(leftStick: GamepadStick(right: 0.5, up: 0), leftTrigger: 7, buttons: .b)
        ], tilt: -0.5)
        #expect(joined == GamepadState(
            leftStick: GamepadStick(right: -0.5, up: 1),
            leftTrigger: 7,
            rightTrigger: 9,
            buttons: [.a, .b]
        ))
    }

    @Test("A trigger has a break and a reset, and walking is silent [control:gamepad-feel]")
    func triggerFeelsLikeATrigger() {
        #expect(GamepadFeel.between([], [.rightTrigger, .a]) == .trigger)
        #expect(GamepadFeel.between([.rightTrigger], [.a]) == .button)
        #expect(GamepadFeel.between([.rightTrigger], []) == .triggerReset)
        #expect(GamepadFeel.between([.a], []) == nil)
        #expect(GamepadFeel.between([.up], [.up, .left]) == .edge)
        #expect(GamepadFeel.between([], [.moveUp, .moveLeft]) == nil)
    }

    @Test("A saved key keeps its value, and an empty one does not load [control:gamepad-key-file]")
    func savedKeysLoadAgain() throws {
        for key in [GameKey.key(13), .mouse(.right)] {
            #expect(try JSONDecoder().decode(GameKey.self, from: JSONEncoder().encode(key)) == key)
        }
        for wrong in ["{}", "{\"mouse\":9}"] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(GameKey.self, from: Data(wrong.utf8)) }
        }
    }

    private typealias Finger = GamepadTouchEngine.Finger

    private func finger(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> Finger {
        Finger(id: id, place: CGPoint(x: x, y: y))
    }

    private func middle(_ control: GamepadControl) -> CGPoint {
        let frame = layout.frame(of: control)
        return CGPoint(x: frame.midX, y: frame.midY)
    }
}
