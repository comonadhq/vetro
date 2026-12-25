import CoreGraphics
import CoreProtocol

public extension InputSurfaceGeometry {
    func shows(_ rect: CGRect) -> Bool {
        let topLeft = shownPoint(of: CGPoint(x: rect.minX, y: rect.minY))
        let bottomRight = shownPoint(of: CGPoint(x: rect.maxX, y: rect.maxY))
        return topLeft.x < 1 && topLeft.y < 1 && bottomRight.x > 0 && bottomRight.y > 0
    }

    func shows(windowOf processID: Int32, at frame: CGRect?) -> Bool {
        guard case let .window(geometry) = self else {
            return true
        }
        let shown = geometry.windowFrameGlobalPoints
        return geometry.identity.ownerPID == processID && (frame.map { frame in
            abs(frame.minX - shown.x) <= 1 && abs(frame.minY - shown.y) <= 1
                && abs(frame.width - shown.width) <= 1 && abs(frame.height - shown.height) <= 1
        } ?? true)
    }

    func cursorPlace(of rect: CGRect) -> TextCursorPlace? {
        let topLeft = shownPoint(of: CGPoint(x: rect.minX, y: rect.minY))
        let bottomRight = shownPoint(of: CGPoint(x: rect.maxX, y: rect.maxY))
        let middle = CGPoint(x: (topLeft.x + bottomRight.x) / 2, y: (topLeft.y + bottomRight.y) / 2)
        guard (0 ... 1).contains(middle.x), (0 ... 1).contains(middle.y) else {
            return nil
        }
        return try? TextCursorPlace(
            surfaceRevision: surface.revision,
            left: Self.clamped(topLeft.x),
            top: Self.clamped(topLeft.y),
            right: Self.clamped(bottomRight.x),
            bottom: Self.clamped(bottomRight.y)
        )
    }

    private func shownPoint(of point: CGPoint) -> CGPoint {
        switch self {
        case let .display(_, _, bounds):
            return CGPoint(
                x: (point.x - bounds.originX) / bounds.width,
                y: (point.y - bounds.originY) / bounds.height
            )
        case let .window(geometry):
            let (frame, content) = (geometry.windowFrameGlobalPoints, geometry.contentInWindowPoints)
            let video = geometry.contentInVideoPixels
            let localX = (point.x - frame.x - content.x) / content.width
            let localY = (point.y - frame.y - content.y) / content.height
            return CGPoint(
                x: (video.x + localX * video.width) / Double(geometry.videoSize.width),
                y: (video.y + localY * video.height) / Double(geometry.videoSize.height)
            )
        }
    }

    private static func clamped(_ value: CGFloat) -> Float {
        Float(min(1, max(0, value)))
    }
}
