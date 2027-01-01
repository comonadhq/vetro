import CoreGraphics
import Foundation

struct MacView {
    var desktop = SampleDesktop()
    var arrow: CGPoint?
}

struct DesktopPlan {
    let pixels: CGSize

    var scale: CGFloat {
        min(pixels.width / SampleDesktop.size.width, pixels.height / SampleDesktop.size.height)
    }

    var area: CGSize {
        CGSize(width: pixels.width / scale, height: pixels.height / scale)
    }

    func share(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x + (area.width - SampleDesktop.size.width) / 2) / area.width,
            y: (point.y + (area.height - SampleDesktop.size.height) / 2) / area.height
        )
    }
}

final class SessionPainter {
    private var desktops: [String: CGImage] = [:]
    private var overlays: [String: CGImage] = [:]

    func draw(
        _ still: SessionStill,
        named name: String,
        showing view: MacView,
        in frame: DeviceFrame,
        on stage: Stage
    ) throws {
        try draw(view, in: frame.rect(still.picture), on: stage)
        try drawOverlay(of: still, named: name, in: frame, on: stage)
    }

    func drawOverlay(of still: SessionStill, named name: String, in frame: DeviceFrame, on stage: Stage) throws {
        try stage.draw(overlay(still.overlay.image, named: name, size: frame.screen.size), in: frame.screen)
    }

    func draw(_ view: MacView, in rect: CGRect, on stage: Stage) throws {
        let plan = DesktopPlan(pixels: rect.size)
        stage.context.saveGState()
        stage.context.clip(to: rect)
        stage.canvas.fill(rect, .rgb(0))
        try stage.draw(desktop(view.desktop, size: rect.size), in: rect)
        if let arrow = view.arrow {
            let share = plan.share(arrow)
            stage.arrow(
                at: CGPoint(x: rect.minX + share.x * rect.width, y: rect.minY + share.y * rect.height),
                height: max(20, rect.width * 0.045)
            )
        }
        stage.context.restoreGState()
    }

    private func desktop(_ desktop: SampleDesktop, size: CGSize) throws -> CGImage {
        let pixels = CGSize(width: size.width.rounded(), height: size.height.rounded())
        let key = "\(desktop.order) \(desktop.done.sorted()) \(desktop.typed) \(pixels)"
        if let kept = desktops[key] {
            return kept
        }
        guard let image = desktop.image(pixels: pixels) else {
            throw MediaError(description: "no memory for the sample Mac")
        }
        desktops[key] = image
        return image
    }

    private func overlay(_ image: CGImage, named name: String, size: CGSize) throws -> CGImage {
        let pixels = CGSize(width: size.width.rounded(), height: size.height.rounded())
        let key = "\(name) \(pixels)"
        if let kept = overlays[key] {
            return kept
        }
        guard let context = Bitmap.context(on: nil, width: Int(pixels.width), height: Int(pixels.height)) else {
            throw MediaError(description: "no memory for a sample screen")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: pixels))
        guard let small = context.makeImage() else {
            throw MediaError(description: "no memory for a sample screen")
        }
        overlays[key] = small
        return small
    }
}
