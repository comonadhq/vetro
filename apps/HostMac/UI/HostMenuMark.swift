import AppKit
import SwiftUI

@MainActor
enum HostMenuMark {
    static let normal = draw(needsOwner: false)
    static let needsOwner = draw(needsOwner: true)

    private static func draw(needsOwner: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(VetroMarkShape().path(in: rect).cgPath)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fillPath()
            if needsOwner {
                let dot = CGRect(x: rect.maxX - 6, y: rect.minY, width: 6, height: 6)
                context.setBlendMode(.clear)
                context.fillEllipse(in: dot.insetBy(dx: -1.5, dy: -1.5))
                context.setBlendMode(.normal)
                context.fillEllipse(in: dot)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
