import CoreProtocol

public extension InputSurfaceGeometry {
    func pictureFrame(x: Double, y: Double, width: Double, height: Double) -> PictureFrame? {
        guard let start = share(x: x, y: y), let end = share(x: x + width, y: y + height) else {
            return nil
        }
        let whole = Double(PictureFrame.whole)
        let left = UInt16(start.x * whole)
        let top = UInt16(start.y * whole)
        return try? PictureFrame(
            x: left,
            y: top,
            width: UInt16(end.x * whole) - left,
            height: UInt16(end.y * whole) - top
        )
    }

    private func share(x: Double, y: Double) -> (x: Double, y: Double)? {
        let point: (x: Double, y: Double) = switch self {
        case let .display(_, _, bounds):
            ((x - bounds.originX) / bounds.width, (y - bounds.originY) / bounds.height)
        case let .window(geometry):
            geometry.share(x: x, y: y)
        }
        return (0 ... 1).contains(point.x) && (0 ... 1).contains(point.y) ? point : nil
    }
}

private extension WindowInputGeometry {
    func share(x: Double, y: Double) -> (x: Double, y: Double) {
        let localX = (x - windowFrameGlobalPoints.x - contentInWindowPoints.x) / contentInWindowPoints.width
        let localY = (y - windowFrameGlobalPoints.y - contentInWindowPoints.y) / contentInWindowPoints.height
        return (
            (contentInVideoPixels.x + localX * contentInVideoPixels.width) / Double(videoSize.width),
            (contentInVideoPixels.y + localY * contentInVideoPixels.height) / Double(videoSize.height)
        )
    }
}
