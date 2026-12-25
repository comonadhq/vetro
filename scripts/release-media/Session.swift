import CoreGraphics
import Foundation

struct MacView {
    var desktop = SampleDesktop()
    var arrow: CGPoint?
    var window = SampleDesktop.Window.tripPlan
    var windowShare: CGFloat = 0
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

    func share(_ rect: CGRect) -> CGRect {
        CGRect(
            origin: share(rect.origin),
            size: CGSize(width: rect.width / area.width, height: rect.height / area.height)
        )
    }

    func camera(on window: SampleDesktop.Window, share: CGFloat) -> CGRect {
        let frame = self.share(window.frame)
        let side = max(frame.width, frame.height)
        let near = CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)
        return CGRect(
            x: near.minX * share,
            y: near.minY * share,
            width: 1 + (near.width - 1) * share,
            height: 1 + (near.height - 1) * share
        )
    }
}

final class SessionPainter {
    private static let closeUp: CGFloat = 2.4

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
        let camera = plan.camera(on: view.window, share: view.windowShare)
        let whole = CGRect(
            x: rect.minX - camera.minX / camera.width * rect.width,
            y: rect.minY - camera.minY / camera.height * rect.height,
            width: rect.width / camera.width,
            height: rect.height / camera.height
        )
        stage.context.saveGState()
        stage.context.clip(to: rect)
        stage.canvas.fill(rect, .rgb(0))
        try stage.draw(desktop(view.desktop, size: rect.size, isClose: view.windowShare > 0), in: whole)
        if view.windowShare > 0 {
            stage.canvas.fill(rect, .rgb(0, min(1, view.windowShare * 1.4)))
            try drawWindow(of: view, plan: plan, whole: whole, on: stage)
        }
        if let arrow = view.arrow {
            let share = plan.share(arrow)
            stage.arrow(
                at: CGPoint(x: whole.minX + share.x * whole.width, y: whole.minY + share.y * whole.height),
                height: max(20, whole.width * 0.045)
            )
        }
        stage.context.restoreGState()
    }

    private func drawWindow(of view: MacView, plan: DesktopPlan, whole: CGRect, on stage: Stage) throws {
        let share = plan.share(view.window.frame)
        let place = CGRect(
            x: whole.minX + share.minX * whole.width,
            y: whole.minY + share.minY * whole.height,
            width: share.width * whole.width,
            height: share.height * whole.height
        )
        let corner = 14 / plan.area.width * whole.width
        stage.context.saveGState()
        stage.context.addPath(CGPath(roundedRect: place, cornerWidth: corner, cornerHeight: corner, transform: nil))
        stage.context.clip()
        var alone = view.desktop
        alone.order = [view.window]
        try stage.draw(desktop(alone, size: plan.pixels, isClose: true), in: whole)
        stage.context.restoreGState()
    }

    private func desktop(_ desktop: SampleDesktop, size: CGSize, isClose: Bool) throws -> CGImage {
        let scale = isClose ? Self.closeUp : 1
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let key = "\(desktop.order) \(desktop.doneTasks) \(desktop.typed) \(pixels)"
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
