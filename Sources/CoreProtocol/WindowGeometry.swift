import Foundation

public struct SurfaceRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) throws(ProtocolError) {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              width > 0, height > 0, (x + width).isFinite, (y + height).isFinite
        else {
            throw .valueOutOfRange("surface rect")
        }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct GlobalPointerPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct WindowInputGeometry: Equatable, Sendable {
    public let identity: WindowIdentity
    public let surface: SurfaceToken
    public let windowFrameGlobalPoints: SurfaceRect
    public let contentInWindowPoints: SurfaceRect
    public let contentInVideoPixels: SurfaceRect
    public let videoSize: ViewportPixels

    public init(
        identity: WindowIdentity,
        surface: SurfaceToken,
        windowFrameGlobalPoints: SurfaceRect,
        contentInWindowPoints: SurfaceRect,
        contentInVideoPixels: SurfaceRect,
        videoSize: ViewportPixels
    ) throws(ProtocolError) {
        guard contentInWindowPoints.x >= 0, contentInWindowPoints.y >= 0,
              contentInWindowPoints.x + contentInWindowPoints.width <= windowFrameGlobalPoints.width + 0.001,
              contentInWindowPoints.y + contentInWindowPoints.height <= windowFrameGlobalPoints.height + 0.001,
              contentInVideoPixels.x >= 0, contentInVideoPixels.y >= 0,
              contentInVideoPixels.x + contentInVideoPixels.width <= Double(videoSize.width) + 0.001,
              contentInVideoPixels.y + contentInVideoPixels.height <= Double(videoSize.height) + 0.001
        else {
            throw .valueOutOfRange("content outside surface")
        }
        self.identity = identity
        self.surface = surface
        self.windowFrameGlobalPoints = windowFrameGlobalPoints
        self.contentInWindowPoints = contentInWindowPoints
        self.contentInVideoPixels = contentInVideoPixels
        self.videoSize = videoSize
    }

    public func point(normalizedX: Float, normalizedY: Float) -> GlobalPointerPoint? {
        guard normalizedX.isFinite, normalizedY.isFinite,
              normalizedX >= 0, normalizedX <= 1, normalizedY >= 0, normalizedY <= 1
        else {
            return nil
        }
        let pixelX = Double(normalizedX) * Double(videoSize.width)
        let pixelY = Double(normalizedY) * Double(videoSize.height)
        let localX = (pixelX - contentInVideoPixels.x) / contentInVideoPixels.width
        let localY = (pixelY - contentInVideoPixels.y) / contentInVideoPixels.height
        guard localX >= 0, localX <= 1, localY >= 0, localY <= 1 else {
            return nil
        }
        return GlobalPointerPoint(
            x: windowFrameGlobalPoints.x + contentInWindowPoints.x + localX * contentInWindowPoints.width,
            y: windowFrameGlobalPoints.y + contentInWindowPoints.y + localY * contentInWindowPoints.height
        )
    }
}
