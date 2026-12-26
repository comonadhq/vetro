import CoreGraphics
import CoreProtocol
import Foundation

struct ScrollVelocitySample: Equatable, Sendable {
    let deltaX: CGFloat
    let deltaY: CGFloat
    let dt: TimeInterval
    let timestamp: TimeInterval
}

struct ScrollVelocityTracker: Equatable, Sendable {
    static let velocityWindowSeconds: TimeInterval = 0.08
    static let stalePauseThresholdSeconds: TimeInterval = 0.075
    static let minSampleDeltaSeconds: TimeInterval = 1.0 / 120.0
    private static let maxBufferedSamples = 8

    private var samples: [ScrollVelocitySample] = []
    private var previousTimestamp: TimeInterval?

    mutating func reset(at timestamp: TimeInterval? = nil) {
        samples.removeAll()
        previousTimestamp = timestamp
    }

    mutating func record(dx: CGFloat, dy: CGFloat, at timestamp: TimeInterval) {
        guard dx.isFinite, dy.isFinite, timestamp.isFinite else {
            return
        }
        if let lastTimestamp = samples.last?.timestamp, timestamp < lastTimestamp {
            samples.removeAll()
            previousTimestamp = timestamp
            return
        }
        let rawDt = previousTimestamp.map { timestamp - $0 } ?? Self.minSampleDeltaSeconds
        let dt = max(rawDt, Self.minSampleDeltaSeconds)
        previousTimestamp = timestamp

        samples.removeAll { timestamp - $0.timestamp > Self.velocityWindowSeconds }
        samples.append(ScrollVelocitySample(deltaX: dx, deltaY: dy, dt: dt, timestamp: timestamp))
        if samples.count > Self.maxBufferedSamples {
            samples.removeFirst(samples.count - Self.maxBufferedSamples)
        }
    }

    func velocity(at liftTimestamp: TimeInterval) -> CGVector {
        guard liftTimestamp.isFinite,
              let latest = samples.last,
              liftTimestamp >= latest.timestamp,
              liftTimestamp - latest.timestamp <= Self.stalePauseThresholdSeconds
        else {
            return .zero
        }
        let recent = samples.filter { liftTimestamp - $0.timestamp <= Self.velocityWindowSeconds }
        guard !recent.isEmpty else {
            return .zero
        }
        var sumDx: CGFloat = 0
        var sumDy: CGFloat = 0
        var sumDt: TimeInterval = 0
        for sample in recent {
            sumDx += sample.deltaX
            sumDy += sample.deltaY
            sumDt += sample.dt
        }
        let span = max(sumDt, Self.minSampleDeltaSeconds)
        return CGVector(dx: sumDx / span, dy: sumDy / span)
    }
}

struct ScrollMomentumCoast: Equatable, Sendable {
    static let minStartSpeed: Double = 180.0
    static let maxStartSpeed: Double = 6000.0
    static let stopSpeed: Double = 24.0
    static let decayRatePerSecond: Double = 3.2
    static let maxSteps = 180

    enum State: Equatable, Sendable {
        case pendingBegin
        case coasting
        case finished
    }

    private(set) var velocityX: Double
    private(set) var velocityY: Double
    private(set) var state: State
    private(set) var emittedSteps = 0
    private var steps: ScrollSteps

    var isFinished: Bool {
        state == .finished
    }

    init?(velocityX: Double, velocityY: Double, steps: ScrollSteps = .raw) {
        guard velocityX.isFinite, velocityY.isFinite else {
            return nil
        }
        let speed = hypot(velocityX, velocityY)
        guard speed >= Self.minStartSpeed else {
            return nil
        }
        if speed > Self.maxStartSpeed {
            let scale = Self.maxStartSpeed / speed
            self.velocityX = velocityX * scale
            self.velocityY = velocityY * scale
        } else {
            self.velocityX = velocityX
            self.velocityY = velocityY
        }
        state = .pendingBegin
        self.steps = steps
    }

    mutating func stepMomentum(dt: TimeInterval) -> InputEvent? {
        guard state != .finished, dt.isFinite, dt > 0 else {
            return nil
        }
        let clampedDt = min(dt, 0.1)
        let decay = exp(-Self.decayRatePerSecond * clampedDt)
        let integralFactor = (1.0 - decay) / Self.decayRatePerSecond
        let dx = velocityX * integralFactor
        let dy = velocityY * integralFactor
        velocityX *= decay
        velocityY *= decay
        emittedSteps += 1
        let step = steps.next(dx: dx, dy: dy)

        switch state {
        case .pendingBegin:
            state = .coasting
            return .scroll(deltaX: step.x, deltaY: step.y, isPrecise: true, phase: .momentum(.began))
        case .coasting:
            if hypot(velocityX, velocityY) <= Self.stopSpeed || emittedSteps >= Self.maxSteps {
                state = .finished
                return .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .momentum(.ended))
            }
            return .scroll(deltaX: step.x, deltaY: step.y, isPrecise: true, phase: .momentum(.changed))
        case .finished:
            return nil
        }
    }
}
