import CoreGraphics
import Foundation

struct PointerSurface: Equatable, Sendable {
    let bounds: CGRect
    let pictureSize: CGSize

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
