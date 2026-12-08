import CoreGraphics
import QuartzCore
import UIKit

@MainActor
final class TrackpadDotFieldRenderer {
    private static let dotSpriteSize: CGFloat = 8
    private static let dotTexture: CGImage? = makeDotTexture()

    private(set) var field: TrackpadDotField
    private let isReduceMotionEnabled: @MainActor () -> Bool
    private var reduceMotionProxy: ReduceMotionProxy?
    private let containerLayer: CALayer = {
        let layer = CALayer()
        layer.allowsGroupOpacity = false
        return layer
    }()

    private var layerPool: [CALayer] = []
    private(set) var visibleDotLayerCount = 0
    private var activePinchTouchCount = 0
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var isAttachedToWindow = false

    init(
        isReduceMotionEnabled: @escaping @MainActor () -> Bool = { UIAccessibility.isReduceMotionEnabled },
        notificationCenter: NotificationCenter = .default
    ) {
        self.isReduceMotionEnabled = isReduceMotionEnabled
        field = TrackpadDotField(isReducedMotion: isReduceMotionEnabled())
        let proxy = ReduceMotionProxy(notificationCenter: notificationCenter) { [weak self] in
            self?.refreshReducedMotion()
        }
        reduceMotionProxy = proxy
        notificationCenter.addObserver(
            proxy,
            selector: #selector(ReduceMotionProxy.handleNotification),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil
        )
    }

    var isAnimationRunning: Bool {
        displayLink != nil
    }

    func attach(to view: UIView) {
        if containerLayer.superlayer !== view.layer {
            view.layer.addSublayer(containerLayer)
        }
        containerLayer.frame = view.bounds
    }

    func updateWindowAttachment(isAttached: Bool) {
        isAttachedToWindow = isAttached
        if isAttached {
            syncDisplayLink()
        } else {
            stopDisplayLink()
        }
    }

    func updateLayout(bounds: CGRect, previewPoint: CGPoint?) {
        field.isReducedMotion = isReduceMotionEnabled()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = bounds
        CATransaction.commit()
        field.resize(to: bounds.size)
        field.setPreviewTouch(previewPoint)
        renderCurrentDots()
        syncDisplayLink()
    }

    func touchesBegan(_ samples: [(TrackpadDotTouchID, CGPoint)]) {
        guard !samples.isEmpty else {
            return
        }
        field.isReducedMotion = isReduceMotionEnabled()
        for (id, point) in samples {
            field.touchBegan(id: id, at: point)
        }
        renderCurrentDots()
        syncDisplayLink()
    }

    func touchesMoved(_ samples: [(TrackpadDotTouchID, CGPoint)]) {
        guard !samples.isEmpty else {
            return
        }
        for (id, point) in samples {
            field.touchMoved(id: id, to: point)
        }
        syncDisplayLink()
    }

    func touchesEnded(_ ids: [TrackpadDotTouchID]) {
        guard !ids.isEmpty else {
            return
        }
        for id in ids {
            field.touchEnded(id: id)
        }
        syncDisplayLink()
    }

    func endAllTouches() {
        activePinchTouchCount = 0
        field.endAllTouches()
        syncDisplayLink()
    }

    func triggerPulseAtActiveCentroid() {
        guard let centroid = field.activeCentroid else {
            return
        }
        field.triggerPulse(at: centroid)
        syncDisplayLink()
    }

    func syncPinchTouches(from recognizer: UIPinchGestureRecognizer, in view: UIView, isActive: Bool) {
        guard isActive, recognizer.state == .began || recognizer.state == .changed else {
            endPinchTouches()
            return
        }
        let count = recognizer.numberOfTouches
        if count < activePinchTouchCount {
            touchesEnded((count ..< activePinchTouchCount).map(TrackpadDotTouchID.pinch))
        }
        let points = (0 ..< count).map { (TrackpadDotTouchID.pinch($0), recognizer.location(ofTouch: $0, in: view)) }
        if recognizer.state == .began || activePinchTouchCount == 0 {
            touchesBegan(points)
        } else {
            touchesMoved(points)
        }
        activePinchTouchCount = count
    }

    func endPinchTouches() {
        guard activePinchTouchCount > 0 else {
            return
        }
        let ids = (0 ..< activePinchTouchCount).map(TrackpadDotTouchID.pinch)
        activePinchTouchCount = 0
        touchesEnded(ids)
    }

    func stepFrame(dt: Double) {
        field.step(dt: dt)
        renderCurrentDots()
        if !field.isAnimating {
            stopDisplayLink()
        }
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }
}

private extension TrackpadDotFieldRenderer {
    func syncDisplayLink() {
        if field.isAnimating, isAttachedToWindow {
            startDisplayLinkIfNeeded()
        } else if !field.isAnimating {
            stopDisplayLink()
        }
    }

    func startDisplayLinkIfNeeded() {
        guard displayLink == nil else {
            return
        }
        let proxy = DisplayLinkProxy { [weak self] link in
            guard let self else {
                link.invalidate()
                return
            }
            self.handleDisplayLinkTick(link)
        }
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    func refreshReducedMotion() {
        field.isReducedMotion = isReduceMotionEnabled()
        renderCurrentDots()
        syncDisplayLink()
    }

    func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTimestamp.map { now - $0 } ?? (1.0 / 60.0)
        lastTimestamp = now
        stepFrame(dt: dt)
    }

    func renderCurrentDots() {
        let samples = field.visibleDots()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ensurePoolCapacity(samples.count)
        for index in samples.indices {
            let sample = samples[index]
            let layer = layerPool[index]
            layer.isHidden = false
            layer.position = sample.position
            layer.opacity = Float(sample.opacity)
            layer.transform = CATransform3DMakeScale(sample.scale, sample.scale, 1)
        }
        if visibleDotLayerCount > samples.count {
            for index in samples.count ..< visibleDotLayerCount {
                layerPool[index].isHidden = true
            }
        }
        visibleDotLayerCount = samples.count
        CATransaction.commit()
    }

    func ensurePoolCapacity(_ needed: Int) {
        guard layerPool.count < needed else {
            return
        }
        let spriteBounds = CGRect(x: 0, y: 0, width: Self.dotSpriteSize, height: Self.dotSpriteSize)
        for _ in layerPool.count ..< needed {
            let layer = CALayer()
            layer.bounds = spriteBounds
            layer.contents = Self.dotTexture
            layer.contentsGravity = .resizeAspect
            layer.isHidden = true
            containerLayer.addSublayer(layer)
            layerPool.append(layer)
        }
    }

    static func makeDotTexture() -> CGImage? {
        let size = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        let components: [CGFloat] = [
            1, 1, 1, 1.00,
            1, 1, 1, 0.98,
            1, 1, 1, 0.30,
            1, 1, 1, 0.06,
            1, 1, 1, 0.00
        ]
        let locations: [CGFloat] = [0.0, 0.44, 0.54, 0.72, 1.0]
        guard let gradient = CGGradient(
            colorSpace: colorSpace,
            colorComponents: components,
            locations: locations,
            count: locations.count
        ) else {
            return nil
        }
        let center = CGPoint(x: CGFloat(size) * 0.5, y: CGFloat(size) * 0.5)
        let radius = CGFloat(size) * 0.5
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsBeforeStartLocation]
        )
        return context.makeImage()
    }
}

@MainActor
private final class DisplayLinkProxy: NSObject {
    private let onTick: @MainActor (CADisplayLink) -> Void

    init(onTick: @escaping @MainActor (CADisplayLink) -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick(link)
    }
}

private final class ReduceMotionProxy: NSObject {
    private let notificationCenter: NotificationCenter
    private let onChange: @MainActor () -> Void

    init(notificationCenter: NotificationCenter, onChange: @escaping @MainActor () -> Void) {
        self.notificationCenter = notificationCenter
        self.onChange = onChange
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    @MainActor
    @objc func handleNotification() {
        onChange()
    }
}
