import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The Fingers for the iPhone Simulator")
struct SimulatorFingerEngineTests {
    @Test("One finger taps, holds and drags like a finger on an iPhone [control:sim-engine-one]")
    func oneFingerIsOneFinger() {
        var tap = SimulatorFingerEngine()
        #expect(tap.began([finger(1, 10, 10)]).isEmpty)
        #expect(tap.ended([finger(1, 12, 10)]).map(name) == ["move 10", "down 10", "up 10"])

        var hold = SimulatorFingerEngine()
        _ = hold.began([finger(1, 10, 10)])
        #expect(hold.landed().map(name) == ["move 10", "down 10"])
        #expect(hold.landed().isEmpty)
        #expect(hold.ended([finger(1, 10, 10)]).map(name) == ["move 10", "up 10"])

        var drag = SimulatorFingerEngine()
        _ = drag.began([finger(1, 10, 10)])
        #expect(drag.moved([finger(1, 13, 10)]).isEmpty)
        #expect(drag.moved([finger(1, 20, 10)]).map(name) == ["move 10", "down 10", "move 20"])
        #expect(drag.moved([finger(1, 30, 10)]).map(name) == ["move 30"])
        #expect(drag.ended([finger(1, 40, 10)]).map(name) == ["move 40", "up 40"])
        #expect(drag.mode == .idle)
    }

    @Test("Two fingers that land together give no tap before the pinch [control:sim-engine-two]")
    func twoFingersGiveNoTap() {
        var engine = SimulatorFingerEngine()
        #expect(engine.began([finger(1, 10, 10)]).isEmpty)
        #expect(engine.began([finger(2, 50, 10)]).map(name) == ["fingers 10 50"])
        #expect(engine.landed().isEmpty)
        #expect(engine.moved([finger(2, 60, 10)]).map(name) == ["fingers 10 60"])
        #expect(engine.moved([finger(2, 60, 10)]).isEmpty)
        #expect(engine.began([finger(3, 90, 10)]).isEmpty)
        #expect(engine.moved([finger(3, 95, 10)]).isEmpty)
        #expect(engine.ended([finger(1, 5, 10)]).map(name) == ["fingers 5 60", "fingers up"])
        #expect(engine.moved([finger(2, 70, 10)]).isEmpty)
        #expect(engine.ended([finger(2, 70, 10), finger(3, 95, 10)]).isEmpty)
        #expect(engine.mode == .idle)
    }

    @Test("A second finger that comes late ends the touch of the first one [control:sim-engine-late]")
    func lateFingerEndsTheFirstTouch() {
        var engine = SimulatorFingerEngine()
        _ = engine.began([finger(1, 10, 10)])
        _ = engine.landed()
        #expect(engine.began([finger(2, 50, 10)]).map(name) == ["up 10", "fingers 10 50"])
        #expect(engine.cancel().map(name) == ["fingers up"])
        #expect(engine == SimulatorFingerEngine())
    }

    @Test(
        "Random fingers leave nothing on the Mac after the last one lifts or after an end [control:sim-engine-random]"
    )
    func randomFingersLeaveNothing() {
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 400 {
            var engine = SimulatorFingerEngine()
            var mac = MacTouches()
            var down: [Int: CGPoint] = [:]
            for step in 0 ..< 40 {
                switch Int.random(in: 0 ..< 10, using: &random) {
                case 0 ..< 3 where down.count < 4:
                    down[step] = CGPoint(x: Int.random(in: 0 ... 99, using: &random), y: 10)
                    mac.read(engine.began([finger(step, down[step]?.x ?? 0, 10)]))
                case 3:
                    mac.read(engine.landed())
                case 4 ..< 8:
                    for id in down.keys {
                        down[id] = CGPoint(x: Int.random(in: 0 ... 99, using: &random), y: 10)
                    }
                    mac.read(engine.moved(down.map { finger($0.key, $0.value.x, $0.value.y) }))
                case 8:
                    mac.read(engine.cancel())
                    #expect(!mac.isTouched)
                    down = [:]
                default:
                    guard let id = down.keys.randomElement(using: &random), let place = down.removeValue(forKey: id)
                    else { continue }
                    mac.read(engine.ended([finger(id, place.x, place.y)]))
                }
                #expect(!mac.hasBoth)
            }
            mac.read(engine.ended(down.map { finger($0.key, $0.value.x, $0.value.y) }))
            #expect(!mac.isTouched)
            #expect(engine.mode == .idle)
        }
    }

    private func finger(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> SimulatorFingerEngine.Finger {
        SimulatorFingerEngine.Finger(
            id: id,
            place: CGPoint(x: x, y: y),
            point: TouchPoint(x: Float(x) / 100, y: Float(y) / 100)
        )
    }

    private func name(_ event: InputEvent) -> String {
        func number(_ x: Float) -> String {
            "\(Int((x * 100).rounded()))"
        }
        return switch event {
        case let .pointerMove(x, _): "move \(number(x))"
        case let .pointerButton(button: .left, isDown: isDown, normalizedX: x, normalizedY: _):
            "\(isDown ? "down" : "up") \(number(x))"
        case let .device(.simulatorFingers(pair)):
            pair.map { "fingers \(number($0.first.x)) \(number($0.second.x))" } ?? "fingers up"
        default: "other"
        }
    }
}

private struct MacTouches {
    private var hasButton = false
    private var hasFingers = false

    var isTouched: Bool {
        hasButton || hasFingers
    }

    var hasBoth: Bool {
        hasButton && hasFingers
    }

    mutating func read(_ events: [InputEvent]) {
        for event in events {
            switch event {
            case let .pointerButton(_, isDown, _, _): hasButton = isDown
            case let .device(.simulatorFingers(pair)): hasFingers = pair != nil
            default: break
            }
        }
    }
}
