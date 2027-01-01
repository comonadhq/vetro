import CoreGraphics
import QuartzCore
import UIKit

@MainActor
final class TrackpadDotFieldRenderer {
    private static let dotSpriteSize: CGFloat = 8
    private static let dotTexture = makeDotTexture(warm: false)
    private static let cueTexture = makeDotTexture(warm: true)

    private(set) var field: TrackpadDotField
    private let isReduceMotionEnabled: @MainActor () -> Bool
    private var reduceMotionProxy: ReduceMotionProxy?
    private let containerLayer: CALayer = {
        let layer = CALayer()
        layer.allowsGroupOpacity = false
        return layer
    }()

    private let restLayer: CAShapeLayer = {
        let layer = CAShapeLayer()
        layer.fillColor = UIColor.white.cgColor
        layer.opacity = 0
        return layer
    }()

    private var layerPool: [CALayer] = []
    private(set) var visibleDotLayerCount = 0
    private(set) var restingDotCount = 0
    var restOpacity: Float {
        get { restLayer.opacity }
        set {
            guard newValue != restLayer.opacity else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            restLayer.opacity = newValue
            CATransaction.commit()
        }
    }

    private var activePinchTouchCount = 0
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var isAttachedToWindow = false
    private var optics = VetroOpticalPolicy()

    var preferredRate: Float { optics.motion == .full && !field.isReducedMotion ? 120 : 30 }

    private var frameRates: CAFrameRateRange {
        CAFrameRateRange(minimum: min(60, preferredRate), maximum: preferredRate, preferred: preferredRate)
    }

    func apply(_ policy: VetroOpticalPolicy) {
        guard optics != policy else { return }
        optics = policy
        if policy.suspended {
            activePinchTouchCount = 0
            field = TrackpadDotField(bounds: field.bounds, isReducedMotion: true, configuration: field.configuration)
        }
        refreshReducedMotion()
    }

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
            view.layer.addSublayer(restLayer)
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
        field.isReducedMotion = optics.motion != .full || isReduceMotionEnabled()
        let hasNewSize = field.bounds != bounds.size
        field.resize(to: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = bounds
        if hasNewSize {
            restLayer.frame = bounds
            restLayer.path = TrackpadRest.path(of: field.dots)
            restingDotCount = field.dots.count
        }
        CATransaction.commit()
        field.previewTouch = optics.suspended ? nil : previewPoint
        renderCurrentDots()
        syncDisplayLink()
    }

    func touchesBegan(_ samples: [(TrackpadDotTouchID, CGPoint)]) {
        guard !optics.suspended, !samples.isEmpty else {
            return
        }
        field.isReducedMotion = optics.motion != .full || isReduceMotionEnabled()
        for (id, point) in samples {
            field.touchBegan(id: id, at: point)
        }
        renderCurrentDots()
        syncDisplayLink()
    }

    func touchesMoved(_ samples: [(TrackpadDotTouchID, CGPoint)]) {
        guard !optics.suspended, !samples.isEmpty else {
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

    func syncPinchPoints(_ points: [CGPoint], isBegan: Bool) {
        guard !optics.suspended, !points.isEmpty else {
            endPinchTouches()
            return
        }
        let samples = points.enumerated().map { (TrackpadDotTouchID.pinch($0.offset), $0.element) }
        if isBegan || points.count != activePinchTouchCount {
            endPinchTouches()
            touchesBegan(samples)
        } else {
            touchesMoved(samples)
        }
        activePinchTouchCount = points.count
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
        if field.isAnimating, isAttachedToWindow, !optics.suspended {
            startDisplayLinkIfNeeded()
        } else {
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
        link.preferredFrameRateRange = frameRates
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    func refreshReducedMotion() {
        field.isReducedMotion = optics.motion != .full || isReduceMotionEnabled()
        displayLink?.preferredFrameRateRange = frameRates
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
            let texture = sample.pulse >= 0.3 ? Self.cueTexture : Self.dotTexture
            if (layer.contents as AnyObject?) !== texture { layer.contents = texture }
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
            layer.contentsGravity = .resizeAspect
            layer.isHidden = true
            containerLayer.addSublayer(layer)
            layerPool.append(layer)
        }
    }

    static func makeDotTexture(warm: Bool) -> CGImage? {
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
            1, 1, 1, 1,
            1, warm ? 0.85 : 0.98, warm ? 0.65 : 1, 1,
            warm ? 1 : 0.72, warm ? 0.56 : 0.82, warm ? 0.25 : 1, 0.94,
            1, 1, 1, 0.28,
            1, 1, 1, 0
        ]
        let locations: [CGFloat] = [0, 0.18, 0.44, 0.55, 1]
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
            startCenter: CGPoint(x: center.x - 6, y: center.y + 6),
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
