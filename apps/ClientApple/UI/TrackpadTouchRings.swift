import CoreGraphics
import UIKit

@MainActor
final class TrackpadTouchRings {
    private static let diameter: CGFloat = 46

    private var rings: [ObjectIdentifier: CAShapeLayer] = [:]
    private var previewRing: CAShapeLayer?

    func show(_ touches: [UITouch], in view: UIView) {
        for touch in touches where rings[ObjectIdentifier(touch)] == nil {
            let ring = Self.makeRing()
            view.layer.addSublayer(ring)
            rings[ObjectIdentifier(touch)] = ring
            Self.place(ring, at: touch.location(in: view))
        }
    }

    func move(_ touches: [UITouch], in view: UIView) {
        for touch in touches {
            if let ring = rings[ObjectIdentifier(touch)] {
                Self.place(ring, at: touch.location(in: view))
            }
        }
    }

    func hide(_ touches: [UITouch]) {
        for touch in touches {
            rings.removeValue(forKey: ObjectIdentifier(touch))?.removeFromSuperlayer()
        }
    }

    func hideAll() {
        for ring in rings.values {
            ring.removeFromSuperlayer()
        }
        rings.removeAll()
    }

    func showPreview(at point: CGPoint?, in view: UIView) {
        guard let point else {
            previewRing?.removeFromSuperlayer()
            previewRing = nil
            return
        }
        let ring = previewRing ?? Self.makeRing()
        if ring.superlayer == nil {
            view.layer.addSublayer(ring)
        }
        previewRing = ring
        Self.place(ring, at: point)
    }

    private static func makeRing() -> CAShapeLayer {
        let ring = CAShapeLayer()
        let radius = diameter / 2
        ring.path = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius, width: diameter, height: diameter)).cgPath
        ring.fillColor = UIColor.white.withAlphaComponent(0.12).cgColor
        ring.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
        ring.lineWidth = 2
        return ring
    }

    private static func place(_ ring: CAShapeLayer, at point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.position = point
        CATransaction.commit()
    }
}
