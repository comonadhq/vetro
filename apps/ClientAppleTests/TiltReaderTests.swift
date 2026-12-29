import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Steering and the lock screen")
@MainActor
struct TiltReaderTests {
    @Test("Steering preempts reflection, and callbacks from earlier sensor runs cannot reach either view")
    func handoff() throws {
        let sensor = TestTiltSensor()
        let source = TiltSource(sensor: sensor)
        let mark = TiltReader(.reflection, source: source)
        let pad = TiltReader(.steering, source: source)
        let view = UIView()
        var reflections: [Double] = []
        var turns: [Double] = []
        mark.start(in: view) { reflections.append($0) }
        let old = try #require(sensor.receive)
        old(0.6, -1, 1)
        old(-0.4, -1, 1.02)
        #expect(reflections == [0.6])
        pad.start(in: view) { turns.append($0) }
        let steer = try #require(sensor.receive)
        old(-0.9, 0, 2)
        steer(0.4, -0.7, 2)
        #expect(turns == [TiltSteering.share(gravityX: 0.4, gravityY: -0.7)])
        pad.stop()
        old(1, 0, 3)
        steer(1, 0, 3)
        sensor.receive?(-2, 0, 3)
        #expect(turns.count == 1 && reflections == [0.6, -1])
        let intervals: [Double] = [1.0 / 15, 1.0 / 60, 1.0 / 15]
        #expect(sensor.intervals == intervals)
        mark.stop()
        #expect(sensor.receive == nil)
    }

    @Test("Closing the lock overlay cannot stop a gamepad or restart its motion manager")
    func independentStop() {
        let sensor = TestTiltSensor()
        let source = TiltSource(sensor: sensor)
        let pad = TiltReader(.steering, source: source)
        let mark = TiltReader(.reflection, source: source)
        let view = UIView()
        var turn = 0.0
        pad.start(in: view) { turn = $0 }
        mark.start(in: view) { _ in Issue.record("The reflection took steering samples") }
        mark.stop()
        sensor.receive?(1, 0, 4)
        #expect(turn == 1)
        let interval = 1.0 / 60
        #expect(sensor.intervals == [interval])
        pad.stop()
        #expect(sensor.receive == nil)
    }

    @Test("Only a visible lock with full motion and transparency uses device tilt")
    func lockPolicy() {
        #expect(VetroOpticalPolicy().reflectsTilt)
        for policy in [
            VetroOpticalPolicy(reduceMotion: true), VetroOpticalPolicy(lowPower: true),
            VetroOpticalPolicy(increasedContrast: true), VetroOpticalPolicy(reduceTransparency: true),
            VetroOpticalPolicy(thermal: .fair), VetroOpticalPolicy(thermal: .serious),
            VetroOpticalPolicy(active: false)
        ] {
            #expect(!policy.reflectsTilt)
        }
    }
}

@MainActor
private final class TestTiltSensor: TiltSensor {
    var isAvailable = true
    var intervals: [Double] = []
    var receive: TiltSample?

    func start(in _: UIView, interval: Double, receive: @escaping TiltSample) {
        intervals.append(interval)
        self.receive = receive
    }

    func stop() { receive = nil }
}
