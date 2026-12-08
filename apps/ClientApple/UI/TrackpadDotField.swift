import CoreGraphics
import Foundation

enum TrackpadDotTouchID: Hashable, Sendable {
    case finger(Int)
    case pinch(Int)
}

struct TrackpadDotSample: Equatable, Sendable {
    let restPosition: CGPoint
    let position: CGPoint
    let opacity: Double
    let scale: Double
}

struct TrackpadDotField: Equatable, Sendable {
    struct Configuration: Equatable, Sendable {
        var spacing: CGFloat = 16
        var influenceRadius: CGFloat = 78
        var pullRadius: CGFloat = 86
        var maxDisplacementRatio: CGFloat = 0.42
        var dragCoupling: Double = 0.34
        var dragVelocityCoupling: Double = 2.2
        var pressLensStrength: Double = 2.4
        var springFrequency: Double = 19.0
        var springDampingRatio: Double = 0.88
        var attackTimeConstant: Double = 0.028
        var decayTimeConstant: Double = 0.145
        var reducedMotionDecayTimeConstant: Double = 0.08
        var presenceAttackTimeConstant: Double = 0.035
        var tapSeedEnergy: Double = 0.58
        var pulseDuration: Double = 0.28
        var pulseMaxRadius: CGFloat = 112
        var pulseBandWidth: CGFloat = 28
        var pulseEnergyBoost: Double = 0.55
        var pulseDisplacementPush: Double = 2.6
        var minimumVisibleEnergy: Double = 0.006

        static let `default` = Self()
    }

    struct DotState: Equatable, Sendable {
        let restPosition: CGPoint
        var energy: Double = 0
        var offsetX: Double = 0
        var offsetY: Double = 0
        var velocityX: Double = 0
        var velocityY: Double = 0

        var isDisplacementAtRest: Bool {
            offsetX == 0 && offsetY == 0 && velocityX == 0 && velocityY == 0
        }
    }

    struct ActiveTouch: Equatable, Sendable {
        var location: CGPoint
        var segmentStart: CGPoint
        var presence: Double
        var pendingDelta: CGVector
    }

    struct TouchSnapshot {
        let location: CGPoint
        let segmentStart: CGPoint
        let presence: Double
        let pendingDelta: CGVector

        var hasMotion: Bool {
            pendingDelta.dx != 0 || pendingDelta.dy != 0
        }
    }

    struct PulseWave: Equatable, Sendable {
        let origin: CGPoint
        var elapsed: Double
    }

    struct StepParameters {
        let dt: Double
        let substeps: Int
        let subDt: Double
        let stiffness: Double
        let damping: Double
        let attackFactor: Double
        let decayFactor: Double
        let maxDisplacement: Double
    }

    let configuration: Configuration
    var isReducedMotion: Bool {
        didSet {
            if isReducedMotion {
                clearDisplacements()
            }
        }
    }

    private(set) var bounds: CGSize
    var dots: [DotState] = []
    var activeTouches: [TrackpadDotTouchID: ActiveTouch] = [:]
    var pulses: [PulseWave] = []
    var previewTouch: CGPoint?
    var hasResidualState = false

    init(
        bounds: CGSize = .zero,
        isReducedMotion: Bool = false,
        configuration: Configuration = .default
    ) {
        self.configuration = configuration
        self.isReducedMotion = isReducedMotion
        self.bounds = bounds
        rebuildLattice()
    }

    var isAnimating: Bool {
        !activeTouches.isEmpty || !pulses.isEmpty || hasResidualState
    }

    var activeCentroid: CGPoint? {
        guard !activeTouches.isEmpty else {
            return nil
        }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for touch in activeTouches.values {
            sumX += touch.location.x
            sumY += touch.location.y
        }
        let divisor = CGFloat(activeTouches.count)
        return CGPoint(x: sumX / divisor, y: sumY / divisor)
    }

    mutating func resize(to newBounds: CGSize) {
        guard newBounds != bounds else {
            return
        }
        bounds = newBounds
        rebuildLattice()
        hasResidualState = false
        guard !dots.isEmpty, !activeTouches.isEmpty else {
            return
        }
        for touch in activeTouches.values {
            seedInitialEnergy(at: touch.location)
        }
        hasResidualState = dots.contains { $0.energy > 0 }
    }

    mutating func touchBegan(id: TrackpadDotTouchID, at location: CGPoint) {
        activeTouches[id] = ActiveTouch(
            location: location,
            segmentStart: location,
            presence: 0.38,
            pendingDelta: .zero
        )
        seedInitialEnergy(at: location)
        hasResidualState = true
    }

    mutating func touchMoved(id: TrackpadDotTouchID, to location: CGPoint) {
        guard var touch = activeTouches[id] else {
            touchBegan(id: id, at: location)
            return
        }
        touch.pendingDelta.dx += location.x - touch.location.x
        touch.pendingDelta.dy += location.y - touch.location.y
        touch.location = location
        activeTouches[id] = touch
        hasResidualState = true
    }

    mutating func touchEnded(id: TrackpadDotTouchID) {
        activeTouches.removeValue(forKey: id)
    }

    mutating func endAllTouches() {
        activeTouches.removeAll()
    }

    mutating func triggerPulse(at location: CGPoint) {
        if pulses.count >= 4 {
            pulses.removeFirst()
        }
        pulses.append(PulseWave(origin: location, elapsed: 0))
        hasResidualState = true
    }

    mutating func setPreviewTouch(_ point: CGPoint?) {
        previewTouch = point
    }

    mutating func step(dt rawDt: Double) {
        let dt = min(max(rawDt, 0), 0.05)
        guard dt > 0 else {
            return
        }
        let snapshots = advanceTouches(dt: dt)
        advancePulses(dt: dt)
        guard !dots.isEmpty else {
            hasResidualState = false
            return
        }
        let params = makeStepParameters(dt: dt)
        var anyActive = false
        for index in dots.indices where updateDot(at: index, touches: snapshots, params: params) {
            anyActive = true
        }
        hasResidualState = anyActive
    }

    func visibleDots() -> [TrackpadDotSample] {
        guard !dots.isEmpty else {
            return []
        }
        if isAnimating {
            return liveVisibleDots()
        }
        if let previewTouch {
            return previewVisibleDots(around: previewTouch)
        }
        return []
    }
}
