import CoreGraphics
import Foundation

enum PointerMover: Equatable, Sendable {
    case picture
    case trackpad
    case mouse
}

enum PictureFollow: Equatable, Sendable {
    case none
    case pointer
    case mouse
}

struct PredictedCursorState: Equatable, Sendable {
    static let minZoomScale: CGFloat = 1.0
    static let maxZoomScale: CGFloat = 8.0

    private(set) var normalizedPosition: CGPoint
    private(set) var zoomScale: CGFloat
    private(set) var viewportOffset: CGPoint
    private(set) var pictureLift: CGFloat = 0
    var pointerMover = PointerMover.picture
    private(set) var settledZoomCount = 0
    var isHoldCueActive: Bool
    var isDragging: Bool
    var dragLock = DragLockCue.none

    init(
        normalizedPosition: CGPoint = CGPoint(x: 0.5, y: 0.5),
        zoomScale: CGFloat = 1.0,
        isHoldCueActive: Bool = false,
        isDragging: Bool = false
    ) {
        self.normalizedPosition = Self.clampedUnitPoint(normalizedPosition)
        self.zoomScale = Self.clampedZoomScale(zoomScale)
        viewportOffset = .zero
        self.isHoldCueActive = isHoldCueActive
        self.isDragging = isDragging
        recenterViewportForPointer()
    }

    @discardableResult
    mutating func movePointer(by delta: CGVector, pictureSize: CGSize) -> CGPoint {
        normalizedPosition = Self.clampedUnitPoint(CGPoint(
            x: normalizedPosition.x + delta.dx / (max(pictureSize.width, 1) * zoomScale),
            y: normalizedPosition.y + delta.dy / (max(pictureSize.height, 1) * zoomScale)
        ))
        pointerMover = .trackpad
        followPointerWithinViewport()
        return normalizedPosition
    }

    @discardableResult
    mutating func applyAbsolutePosition(
        normalizedX: CGFloat,
        normalizedY: CGFloat,
        isFromMouse: Bool = true,
        follow: PictureFollow = .pointer
    ) -> CGPoint {
        normalizedPosition = Self.clampedUnitPoint(CGPoint(x: normalizedX, y: normalizedY))
        pointerMover = isFromMouse ? .mouse : .picture
        guard isFromMouse, follow != .none else {
            return normalizedPosition
        }
        let start = viewportOffset
        followPointerWithinViewport()
        if follow == .mouse {
            normalizedPosition = Self.clampedUnitPoint(CGPoint(
                x: normalizedPosition.x + viewportOffset.x - start.x,
                y: normalizedPosition.y + viewportOffset.y - start.y
            ))
        }
        return normalizedPosition
    }

    mutating func keepMouse(under point: CGPoint, videoSize: CGSize, in containerSize: CGSize) {
        guard isMousePointer else {
            return
        }
        normalizedPosition = normalizedPoint(for: point, in: containerSize, videoSize: videoSize)
    }

    var isMousePointer: Bool {
        pointerMover == .mouse
    }

    mutating func forgetTrackpad() {
        if pointerMover == .trackpad {
            pointerMover = .picture
        }
    }

    var activeViewportCenter: CGPoint {
        guard zoomScale > Self.minZoomScale else {
            return normalizedPosition
        }
        let visibleSpan = 1.0 / zoomScale
        return CGPoint(
            x: viewportOffset.x + visibleSpan * 0.5,
            y: viewportOffset.y + visibleSpan * 0.5
        )
    }

    mutating func setZoomScale(_ scale: CGFloat) {
        setZoomScale(scale, centeredAt: activeViewportCenter)
    }

    mutating func setZoomScale(_ scale: CGFloat, centeredAt center: CGPoint) {
        zoomScale = Self.clampedZoomScale(scale)
        recenterViewport(around: center)
        settleZoom()
    }

    mutating func setZoomScale(
        _ scale: CGFloat,
        anchoringHostPoint hostPoint: CGPoint,
        at containerPoint: CGPoint,
        in containerSize: CGSize,
        videoSize: CGSize
    ) {
        zoomScale = Self.clampedZoomScale(scale)
        guard zoomScale > Self.minZoomScale else {
            viewportOffset = .zero
            return
        }
        let fitted = shownPictureRect(videoSize: videoSize, in: containerSize)
        guard fitted.width > 0, fitted.height > 0 else {
            recenterViewportForPointer()
            return
        }
        let localX = Self.clamp((containerPoint.x - fitted.origin.x) / fitted.width, min: 0, max: 1)
        let localY = Self.clamp((containerPoint.y - fitted.origin.y) / fitted.height, min: 0, max: 1)
        let clampedAnchor = Self.clampedUnitPoint(hostPoint)
        let visibleSpan = 1.0 / zoomScale
        let maxOffset = 1.0 - visibleSpan
        viewportOffset = CGPoint(
            x: Self.clamp(clampedAnchor.x - localX * visibleSpan, min: 0, max: maxOffset),
            y: Self.clamp(clampedAnchor.y - localY * visibleSpan, min: 0, max: maxOffset)
        )
    }

    mutating func restoreZoomViewport(scale: CGFloat, viewportOffset offset: CGPoint) {
        zoomScale = Self.clampedZoomScale(scale)
        guard zoomScale > Self.minZoomScale else {
            viewportOffset = .zero
            return
        }
        let maxOffset = 1.0 - (1.0 / zoomScale)
        viewportOffset = CGPoint(
            x: Self.clamp(offset.x, min: 0, max: maxOffset),
            y: Self.clamp(offset.y, min: 0, max: maxOffset)
        )
    }

    mutating func settleZoom() {
        settledZoomCount += 1
    }

    mutating func resetCueAndDrag() {
        isHoldCueActive = false
        isDragging = false
    }

    private static let filledRest: CGFloat = 0.005

    static func fittedVideoRect(videoSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard containerSize.width > 0, containerSize.height > 0 else {
            return .zero
        }
        guard videoSize.width > 0, videoSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / videoSize.width, containerSize.height / videoSize.height)
        let fittedWidth = videoSize.width * scale
        let fittedHeight = videoSize.height * scale
        let uncovered = 1 - min(fittedWidth / containerSize.width, fittedHeight / containerSize.height)
        guard uncovered > filledRest else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let originX = (containerSize.width - fittedWidth) * 0.5
        let originY = (containerSize.height - fittedHeight) * 0.5
        return CGRect(x: originX, y: originY, width: fittedWidth, height: fittedHeight)
    }

    func shownPictureRect(videoSize: CGSize, in containerSize: CGSize) -> CGRect {
        Self.fittedVideoRect(videoSize: videoSize, in: containerSize).offsetBy(dx: 0, dy: -pictureLift)
    }

    mutating func keepPointer(in band: ClosedRange<CGFloat>?, videoSize: CGSize, containerSize: CGSize) {
        pictureLift = lift(keepingPointerIn: band, videoSize: videoSize, containerSize: containerSize)
    }

    mutating func movePicture(toLift lift: CGFloat) {
        pictureLift = lift
    }

    func lift(
        keepingPointerIn band: ClosedRange<CGFloat>?,
        videoSize: CGSize,
        containerSize: CGSize,
        startsFresh: Bool = false,
        anchor: CGPoint? = nil
    ) -> CGFloat {
        guard let band, anchor != nil || !isMousePointer else {
            return 0
        }
        var start = self
        start.normalizedPosition = anchor ?? normalizedPosition
        if startsFresh {
            start.pictureLift = 0
        }
        guard start.isCursorVisibleInViewport else {
            return start.pictureLift
        }
        let pointerY = start.cursorPoint(in: containerSize, videoSize: videoSize).y
        if pointerY > band.upperBound {
            return start.pictureLift + pointerY - band.upperBound
        }
        return max(0, start.pictureLift - max(0, band.lowerBound - pointerY))
    }

    mutating func show(_ point: CGPoint) {
        var shown = self
        shown.normalizedPosition = Self.clampedUnitPoint(point)
        shown.followPointerWithinViewport()
        viewportOffset = shown.viewportOffset
    }

    var isCursorVisibleInViewport: Bool {
        guard zoomScale > Self.minZoomScale else {
            return true
        }
        let visibleSpan = 1.0 / zoomScale
        let tolerance: CGFloat = 1e-4
        return normalizedPosition.x >= viewportOffset.x - tolerance
            && normalizedPosition.x <= viewportOffset.x + visibleSpan + tolerance
            && normalizedPosition.y >= viewportOffset.y - tolerance
            && normalizedPosition.y <= viewportOffset.y + visibleSpan + tolerance
    }

    func cursorPoint(in viewportSize: CGSize) -> CGPoint {
        let visibleSpan = 1.0 / zoomScale
        let localX = (normalizedPosition.x - viewportOffset.x) / visibleSpan
        let localY = (normalizedPosition.y - viewportOffset.y) / visibleSpan
        return CGPoint(
            x: Self.clamp(localX, min: 0, max: 1) * viewportSize.width,
            y: Self.clamp(localY, min: 0, max: 1) * viewportSize.height
        )
    }

    func cursorPoint(in containerSize: CGSize, videoSize: CGSize) -> CGPoint {
        let fitted = shownPictureRect(videoSize: videoSize, in: containerSize)
        let localPoint = cursorPoint(in: fitted.size)
        return CGPoint(x: fitted.origin.x + localPoint.x, y: fitted.origin.y + localPoint.y)
    }

    func normalizedPoint(for containerPoint: CGPoint, in containerSize: CGSize, videoSize: CGSize) -> CGPoint {
        let fitted = shownPictureRect(videoSize: videoSize, in: containerSize)
        guard fitted.width > 0, fitted.height > 0 else {
            return normalizedPosition
        }
        let localX = Self.clamp((containerPoint.x - fitted.origin.x) / fitted.width, min: 0, max: 1)
        let localY = Self.clamp((containerPoint.y - fitted.origin.y) / fitted.height, min: 0, max: 1)
        let visibleSpan = 1.0 / zoomScale
        return Self.clampedUnitPoint(
            CGPoint(
                x: viewportOffset.x + localX * visibleSpan,
                y: viewportOffset.y + localY * visibleSpan
            )
        )
    }

    private mutating func recenterViewportForPointer() {
        recenterViewport(around: normalizedPosition)
    }

    private mutating func recenterViewport(around center: CGPoint) {
        guard zoomScale > Self.minZoomScale else {
            viewportOffset = .zero
            return
        }
        let clampedCenter = Self.clampedUnitPoint(center)
        let visibleSpan = 1.0 / zoomScale
        let maxOffset = 1.0 - visibleSpan
        viewportOffset = CGPoint(
            x: Self.clamp(clampedCenter.x - visibleSpan * 0.5, min: 0, max: maxOffset),
            y: Self.clamp(clampedCenter.y - visibleSpan * 0.5, min: 0, max: maxOffset)
        )
    }

    private mutating func followPointerWithinViewport() {
        guard zoomScale > 1.0 else {
            viewportOffset = .zero
            return
        }
        let visibleSpan = 1.0 / zoomScale
        let maxOffset = 1.0 - visibleSpan
        let margin = visibleSpan * 0.15

        var nextX = viewportOffset.x
        var nextY = viewportOffset.y

        if normalizedPosition.x < nextX + margin {
            nextX = normalizedPosition.x - margin
        } else if normalizedPosition.x > nextX + visibleSpan - margin {
            nextX = normalizedPosition.x - (visibleSpan - margin)
        }

        if normalizedPosition.y < nextY + margin {
            nextY = normalizedPosition.y - margin
        } else if normalizedPosition.y > nextY + visibleSpan - margin {
            nextY = normalizedPosition.y - (visibleSpan - margin)
        }

        viewportOffset = CGPoint(
            x: Self.clamp(nextX, min: 0, max: maxOffset),
            y: Self.clamp(nextY, min: 0, max: maxOffset)
        )
    }

    private static func clampedUnitPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: clamp(point.x.isFinite ? point.x : 0.5, min: 0, max: 1),
            y: clamp(point.y.isFinite ? point.y : 0.5, min: 0, max: 1)
        )
    }

    static func clampedZoomScale(_ scale: CGFloat) -> CGFloat {
        clamp(scale.isFinite ? scale : minZoomScale, min: minZoomScale, max: maxZoomScale)
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.max(lower, Swift.min(upper, value))
    }
}
