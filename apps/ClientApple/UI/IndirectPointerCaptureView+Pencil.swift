import CoreProtocol
import UIKit

extension IndirectPointerCaptureUIView: UIPencilInteractionDelegate {
    func pencilInteraction(_: UIPencilInteraction, didReceiveTap _: UIPencilInteraction.Tap) {
        switch UIPencilInteraction.preferredTapAction {
        case .ignore, .runSystemShortcut:
            break
        default:
            store.pencilTapped()
        }
    }

    func takesPencil(_ touches: [UITouch], event: UIEvent?, phase: UITouch.Phase) -> Bool {
        let pencil = touches.first { $0.type == .pencil }
        if pencil != nil {
            isPencilTouching = phase == .began || phase == .moved
        }
        guard store.drawsWithPencil, !(store.hasOtherPictureTouch && touches.contains(where: isEarlierFinger)) else {
            return false
        }
        guard let pencil else {
            if phase == .ended || phase == .cancelled {
                suppressedDirectTouches.subtract(touches.map { ObjectIdentifier($0) })
                removeDirectIdentifiers(for: touches)
            }
            return true
        }
        let samples = (event?.coalescedTouches(for: pencil) ?? [pencil]).map(sample)
        switch phase {
        case .began:
            let picture = store.cursorState.shownPictureRect(
                videoSize: store.videoRenderer.videoSize,
                in: bounds.size
            )
            if picture.contains(pencil.preciseLocation(in: self)) {
                store.pictureTouched()
                store.usePencil { $0.began(samples) }
            }
        case .ended:
            store.usePencil { $0.ended(samples) }
            store.pictureTouchEnded()
        case .cancelled:
            store.usePencil { $0.cancelled() }
            store.pictureTouchEnded()
        default:
            store.usePencil { $0.moved(samples) }
        }
        return true
    }

    func pencilHovers(
        _ state: UIGestureRecognizer.State,
        at place: CGPoint,
        altitude: CGFloat,
        azimuth: CGFloat
    ) {
        guard state == .began || state == .changed else {
            pencilHoverChanged(isNear: false)
            return
        }
        guard !isPencilTouching else {
            return
        }
        guard store.drawsWithPencil else {
            hoverChanged(state, at: place, isPencil: true)
            return
        }
        pencilHoverChanged(isNear: true)
        let sample = sample(at: place, pressure: 0, altitude: altitude, azimuth: azimuth)
        store.usePencil { $0.hovered(sample) }
    }

    private func isEarlierFinger(_ touch: UITouch) -> Bool {
        let key = ObjectIdentifier(touch)
        return directTouchIdentifiers[key] != nil || suppressedDirectTouches.contains(key)
    }

    private func sample(of touch: UITouch) -> PencilSample {
        sample(
            at: touch.preciseLocation(in: self),
            pressure: touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : 0,
            altitude: touch.altitudeAngle,
            azimuth: touch.azimuthAngle(in: self)
        )
    }

    private func sample(at place: CGPoint, pressure: CGFloat, altitude: CGFloat, azimuth: CGFloat) -> PencilSample {
        let point = mappedPointerCoordinates(for: place).location
        return PencilSample(
            point: TouchPoint(x: Float(point.x), y: Float(point.y)),
            pressure: Double(pressure),
            altitudeAngle: Double(altitude),
            azimuthAngle: Double(azimuth)
        )
    }
}
