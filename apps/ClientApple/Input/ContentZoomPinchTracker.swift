import CoreGraphics
import CoreProtocol
import Foundation
import UIKit

struct ContentZoomPinchTracker: Equatable, Sendable {
    private(set) var isActive = false
    private var lastScale: CGFloat = 1.0

    mutating func handlePinch(state: UIGestureRecognizer.State, scale: CGFloat) -> [InputEvent] {
        switch state {
        case .began:
            guard scale.isFinite, scale > 0 else {
                reset()
                return []
            }
            isActive = true
            lastScale = scale
            return [.contentZoom(phase: .began, magnificationDelta: 0)]
        case .changed:
            guard isActive, scale.isFinite, scale > 0, lastScale > 0 else {
                return []
            }
            let delta = log(Double(scale / lastScale))
            lastScale = scale
            guard delta.isFinite else {
                return []
            }
            return [.contentZoom(phase: .changed, magnificationDelta: Float(delta))]
        case .ended:
            guard isActive else {
                return []
            }
            let delta = (scale.isFinite && scale > 0 && lastScale > 0)
                ? log(Double(scale / lastScale))
                : 0
            reset()
            let safeDelta = delta.isFinite ? Float(delta) : 0
            return [.contentZoom(phase: .ended, magnificationDelta: safeDelta)]
        case .cancelled, .failed:
            guard isActive else {
                return []
            }
            reset()
            return [.contentZoom(phase: .cancelled, magnificationDelta: 0)]
        case .possible:
            return []
        @unknown default:
            reset()
            return []
        }
    }

    mutating func reset() {
        isActive = false
        lastScale = 1.0
    }
}
