import CoreGraphics
import Foundation

struct TrackingSpeed: Equatable, Sendable {
    static let steps = 1 ... 7
    static let standard = Self(step: 4)
    private static let storageKey = "uk.co.comonad.vetro.client.trackingSpeed"

    let step: Int

    init(step: Int) {
        self.step = min(max(step, Self.steps.lowerBound), Self.steps.upperBound)
    }

    var factor: CGFloat {
        pow(1.3, CGFloat(step - Self.standard.step))
    }

    static func load(from defaults: UserDefaults?) -> Self {
        (defaults?.object(forKey: storageKey) as? Int).map(Self.init(step:)) ?? standard
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(step, forKey: Self.storageKey)
    }
}

struct PointerSurface: Equatable, Sendable {
    let bounds: CGRect
    let pictureSize: CGSize
    var speed = TrackingSpeed.standard

    static func gain(atPointsPerSecond speed: CGFloat) -> CGFloat {
        let slow: (speed: CGFloat, gain: CGFloat) = (40, 0.6)
        let fast: (speed: CGFloat, gain: CGFloat) = (600, 2.4)
        let progress = (speed - slow.speed) / (fast.speed - slow.speed)
        return slow.gain + min(max(progress, 0), 1) * (fast.gain - slow.gain)
    }

    static func pointerDelta(dx: CGFloat, dy: CGFloat, seconds: TimeInterval) -> CGVector {
        let shortestFrame = 1.0 / 240.0
        let gain = gain(atPointsPerSecond: hypot(dx, dy) / max(seconds, shortestFrame))
        return CGVector(dx: dx * gain, dy: dy * gain)
    }
}
