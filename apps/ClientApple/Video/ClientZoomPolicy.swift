import CoreGraphics
import Foundation

enum ClientZoomPolicy {
    static let tapZoom: CGFloat = 2.0
    static let scrubActivationDistancePoints: CGFloat = 8.0
    static let scrubPointsPerDoubling: CGFloat = 42.0
    static let pinchSnapToOneThreshold: CGFloat = 1.03
    private static let tapStopMatchTolerance: CGFloat = 0.05

    static func nextTapZoomScale(from current: CGFloat) -> CGFloat {
        isZoomed(current) ? PredictedCursorState.minZoomScale : tapZoom
    }

    static func isZoomed(_ scale: CGFloat) -> Bool {
        PredictedCursorState.clampedZoomScale(scale) > PredictedCursorState.minZoomScale + tapStopMatchTolerance
    }

    static func shouldActivateScrub(translation: CGSize) -> Bool {
        guard translation.width.isFinite, translation.height.isFinite else {
            return false
        }
        return hypot(translation.width, translation.height) >= scrubActivationDistancePoints
    }

    static func scrubbedZoomScale(startScale: CGFloat, horizontalDelta: CGFloat) -> CGFloat {
        let clampedStart = PredictedCursorState.clampedZoomScale(startScale)
        guard horizontalDelta.isFinite, abs(horizontalDelta) > 0.001 else {
            return clampedStart
        }
        let rawScale = clampedStart * pow(2.0, horizontalDelta / scrubPointsPerDoubling)
        let quantized = (rawScale * 10.0).rounded() / 10.0
        if horizontalDelta > 0, quantized < clampedStart {
            return clampedStart
        }
        if horizontalDelta < 0, quantized > clampedStart {
            return clampedStart
        }
        return PredictedCursorState.clampedZoomScale(quantized)
    }

    static func pinchZoomScale(startScale: CGFloat, gestureScale: CGFloat) -> CGFloat {
        let clampedStart = PredictedCursorState.clampedZoomScale(startScale)
        guard gestureScale.isFinite, gestureScale > 0 else {
            return clampedStart
        }
        return PredictedCursorState.clampedZoomScale(clampedStart * gestureScale)
    }

    static func settledPinchZoomScale(_ scale: CGFloat) -> CGFloat {
        let clamped = PredictedCursorState.clampedZoomScale(scale)
        if clamped <= pinchSnapToOneThreshold {
            return PredictedCursorState.minZoomScale
        }
        return clamped
    }

    static func formatZoomLabel(_ scale: CGFloat, locale: Locale = .current) -> String {
        let digits = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0 ... 1))
            .rounded(rule: .toNearestOrAwayFromZero)
            .locale(locale)
        return "\(Double(PredictedCursorState.clampedZoomScale(scale)).formatted(digits))x"
    }
}

struct ZoomScaleScrubUpdate: Equatable, Sendable {
    let scale: CGFloat
    let anchorCenter: CGPoint
}

enum ZoomScaleGesturePhase: Equatable, Sendable {
    case idle
    case pressing
    case scrubbing(startScale: CGFloat, originX: CGFloat, anchorCenter: CGPoint)

    var isPressed: Bool {
        self != .idle
    }

    var isScrubbing: Bool {
        if case .scrubbing = self {
            return true
        }
        return false
    }

    mutating func update(
        currentScale: CGFloat,
        viewportCenter: CGPoint,
        translation: CGSize
    ) -> ZoomScaleScrubUpdate? {
        let clampedCurrent = PredictedCursorState.clampedZoomScale(currentScale)
        switch self {
        case .idle:
            self = .pressing
            return update(currentScale: clampedCurrent, viewportCenter: viewportCenter, translation: translation)
        case .pressing:
            guard ClientZoomPolicy.shouldActivateScrub(translation: translation) else {
                return nil
            }
            let dx = translation.width.isFinite ? translation.width : 0
            let originX = abs(dx) >= ClientZoomPolicy.scrubActivationDistancePoints
                ? copysign(ClientZoomPolicy.scrubActivationDistancePoints, dx)
                : dx
            self = .scrubbing(startScale: clampedCurrent, originX: originX, anchorCenter: viewportCenter)
            let nextScale = ClientZoomPolicy.scrubbedZoomScale(
                startScale: clampedCurrent,
                horizontalDelta: dx - originX
            )
            guard abs(nextScale - clampedCurrent) >= 0.001 else {
                return nil
            }
            return ZoomScaleScrubUpdate(scale: nextScale, anchorCenter: viewportCenter)
        case let .scrubbing(startScale, originX, anchorCenter):
            let dx = translation.width.isFinite ? translation.width : originX
            let nextScale = ClientZoomPolicy.scrubbedZoomScale(
                startScale: startScale,
                horizontalDelta: dx - originX
            )
            guard abs(nextScale - clampedCurrent) >= 0.001 else {
                return nil
            }
            return ZoomScaleScrubUpdate(scale: nextScale, anchorCenter: anchorCenter)
        }
    }

    mutating func finish(currentScale: CGFloat) -> CGFloat? {
        defer { self = .idle }
        switch self {
        case .idle, .pressing:
            return ClientZoomPolicy.nextTapZoomScale(from: currentScale)
        case .scrubbing:
            return nil
        }
    }

    mutating func cancel() {
        self = .idle
    }
}
