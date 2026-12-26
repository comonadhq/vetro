import CoreGraphics
import CoreProtocol

struct ScrollSteps: Equatable, Sendable {
    static let raw = Self(macPointsPerFingerPoint: nil)

    private let macPointsPerFingerPoint: CGFloat?
    private var rest = CGVector.zero

    init(macPointsPerFingerPoint: CGFloat?) {
        self.macPointsPerFingerPoint = macPointsPerFingerPoint
    }

    mutating func next(dx: CGFloat, dy: CGFloat) -> (x: Float, y: Float) {
        guard let scale = macPointsPerFingerPoint else {
            return (Float(dx), Float(dy))
        }
        let x = rest.dx + dx * scale
        let y = rest.dy + dy * scale
        let whole = (x: x.rounded(.towardZero), y: y.rounded(.towardZero))
        rest = CGVector(dx: x - whole.x, dy: y - whole.y)
        return (Float(whole.x), Float(whole.y))
    }

    init(surface: SurfaceDescriptor?, videoSize: CGSize, containerSize: CGSize, zoomScale: CGFloat) {
        let shownWidth = PredictedCursorState.fittedVideoRect(videoSize: videoSize, in: containerSize).width
        guard let macWidth = surface?.widthInMacPoints, shownWidth > 0 else {
            self.init(macPointsPerFingerPoint: 1)
            return
        }
        self.init(macPointsPerFingerPoint: macWidth / (shownWidth * zoomScale))
    }
}

private extension SurfaceDescriptor {
    var widthInMacPoints: CGFloat? {
        switch self {
        case let .display(display): CGFloat(display.width)
        case let .window(window): CGFloat(window.width) / CGFloat(min(2, max(1, window.scaleFactor)))
        case .unavailable: nil
        }
    }
}
