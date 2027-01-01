import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Steering with the tilt of the device")
@MainActor
struct TiltReaderTests {
    @Test("A new reader takes the sensor, and samples of the earlier one reach nobody")
    func handoff() throws {
        let sensor = TestTiltSensor()
        let source = TiltSource(sensor: sensor)
        let first = TiltReader(source: source)
        let second = TiltReader(source: source)
        let view = UIView()
        var earlier: [Double] = []
        var turns: [Double] = []
        first.start(in: view) { earlier.append($0) }
        let old = try #require(sensor.receive)
        old(0.4, -0.7, 1)
        second.start(in: view) { turns.append($0) }
        old(1, 0, 2)
        sensor.receive?(0.4, -0.7, 2)
        sensor.receive?(.nan, 0, 3)
        let share = TiltSteering.share(gravityX: 0.4, gravityY: -0.7)
        #expect(earlier == [share] && turns == [share])
        first.stop()
        #expect(sensor.receive != nil)
        second.stop()
        #expect(sensor.receive == nil)
        #expect(sensor.intervals == [1.0 / 60, 1.0 / 60])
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
