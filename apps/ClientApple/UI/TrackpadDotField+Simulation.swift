import CoreGraphics
import Foundation

extension TrackpadDotField {
    mutating func clearDisplacements() {
        var anyEnergy = false
        for index in dots.indices {
            dots[index].offsetX = 0
            dots[index].offsetY = 0
            dots[index].velocityX = 0
            dots[index].velocityY = 0
            if dots[index].energy > 0 {
                anyEnergy = true
            }
        }
        hasResidualState = anyEnergy
    }

    mutating func rebuildLattice() {
        let spacing = configuration.spacing
        guard spacing > 0, bounds.width >= spacing, bounds.height >= spacing else {
            dots = []
            return
        }
        let columns = Int(floor((bounds.width - spacing) / spacing)) + 1
        let rows = Int(floor((bounds.height - spacing) / spacing)) + 1
        let originX = (bounds.width - CGFloat(columns - 1) * spacing) * 0.5
        let originY = (bounds.height - CGFloat(rows - 1) * spacing) * 0.5
        var nextDots: [DotState] = []
        nextDots.reserveCapacity(columns * rows)
        for row in 0 ..< rows {
            let y = originY + CGFloat(row) * spacing
            for column in 0 ..< columns {
                let x = originX + CGFloat(column) * spacing
                nextDots.append(DotState(restPosition: CGPoint(x: x, y: y)))
            }
        }
        dots = nextDots
    }

    mutating func seedInitialEnergy(at location: CGPoint) {
        let radius = configuration.influenceRadius
        for index in dots.indices {
            let distance = hypot(dots[index].restPosition.x - location.x, dots[index].restPosition.y - location.y)
            guard distance < radius else {
                continue
            }
            let seeded = Self.radialFalloff(distance: distance, radius: radius) * configuration.tapSeedEnergy
            if seeded > dots[index].energy {
                dots[index].energy = seeded
            }
        }
    }

    mutating func advanceTouches(dt: Double) -> [TouchSnapshot] {
        guard !activeTouches.isEmpty else {
            return []
        }
        let ramp = 1.0 - exp(-dt / configuration.presenceAttackTimeConstant)
        var snapshots: [TouchSnapshot] = []
        snapshots.reserveCapacity(activeTouches.count)
        for id in activeTouches.keys {
            guard var touch = activeTouches[id] else {
                continue
            }
            touch.presence += (1.0 - touch.presence) * ramp
            snapshots.append(
                TouchSnapshot(
                    location: touch.location,
                    segmentStart: touch.segmentStart,
                    presence: touch.presence,
                    pendingDelta: touch.pendingDelta
                )
            )
            touch.segmentStart = touch.location
            touch.pendingDelta = .zero
            activeTouches[id] = touch
        }
        return snapshots
    }

    mutating func advancePulses(dt: Double) {
        guard !pulses.isEmpty else {
            return
        }
        for index in pulses.indices {
            pulses[index].elapsed += dt
        }
        pulses.removeAll { $0.elapsed >= configuration.pulseDuration }
    }

    func makeStepParameters(dt: Double) -> StepParameters {
        let substeps = max(1, Int(ceil(dt / (1.0 / 120.0))))
        let omega = configuration.springFrequency
        let decayTau = isReducedMotion
            ? configuration.reducedMotionDecayTimeConstant
            : configuration.decayTimeConstant
        return StepParameters(
            dt: dt,
            substeps: substeps,
            subDt: dt / Double(substeps),
            stiffness: omega * omega,
            damping: 2.0 * configuration.springDampingRatio * omega,
            attackFactor: 1.0 - exp(-dt / configuration.attackTimeConstant),
            decayFactor: exp(-dt / decayTau),
            maxDisplacement: Double(configuration.spacing * configuration.maxDisplacementRatio)
        )
    }

    mutating func updateDot(
        at index: Int,
        touches: [TouchSnapshot],
        params: StepParameters
    ) -> Bool {
        var dot = dots[index]
        if dot.energy == 0, dot.isDisplacementAtRest, touches.isEmpty, pulses.isEmpty {
            return false
        }
        var targetEnergy = 0.0
        var targetOffsetX = 0.0
        var targetOffsetY = 0.0
        accumulateTouchInfluence(
            for: &dot,
            touches: touches,
            targetEnergy: &targetEnergy,
            targetOffsetX: &targetOffsetX,
            targetOffsetY: &targetOffsetY
        )
        accumulatePulseInfluence(
            restPosition: dot.restPosition,
            targetEnergy: &targetEnergy,
            targetOffsetX: &targetOffsetX,
            targetOffsetY: &targetOffsetY
        )
        updateDotEnergy(&dot, targetEnergy: targetEnergy, params: params)
        updateDotDisplacement(&dot, targetX: targetOffsetX, targetY: targetOffsetY, params: params)
        dots[index] = dot
        return dot.energy > 0 || !dot.isDisplacementAtRest
    }

    func accumulateTouchInfluence(
        for dot: inout DotState,
        touches: [TouchSnapshot],
        targetEnergy: inout Double,
        targetOffsetX: inout Double,
        targetOffsetY: inout Double
    ) {
        let influenceRadius = configuration.influenceRadius
        let pullRadius = configuration.pullRadius
        for touch in touches {
            let segmentDistance = Self.distanceToSegment(
                point: dot.restPosition,
                start: touch.segmentStart,
                end: touch.location
            )
            if segmentDistance < influenceRadius {
                let glow = Self.radialFalloff(distance: segmentDistance, radius: influenceRadius) * touch.presence
                targetEnergy = 1.0 - (1.0 - targetEnergy) * (1.0 - glow)
            }
            guard !isReducedMotion else {
                continue
            }
            let deltaX = dot.restPosition.x - touch.location.x
            let deltaY = dot.restPosition.y - touch.location.y
            let pointDistance = hypot(deltaX, deltaY)
            if pointDistance > 0.001, pointDistance < influenceRadius {
                let normalized = Double(pointDistance / influenceRadius)
                let lens = configuration.pressLensStrength
                    * touch.presence
                    * normalized
                    * (1.0 - normalized * normalized)
                targetOffsetX += Double(deltaX / pointDistance) * lens
                targetOffsetY += Double(deltaY / pointDistance) * lens
            }
            if touch.hasMotion, pointDistance < pullRadius {
                let pullWeight = Self.radialFalloff(distance: pointDistance, radius: pullRadius)
                dot.offsetX += Double(touch.pendingDelta.dx) * configuration.dragCoupling * pullWeight
                dot.offsetY += Double(touch.pendingDelta.dy) * configuration.dragCoupling * pullWeight
                dot.velocityX += Double(touch.pendingDelta.dx) * configuration.dragVelocityCoupling * pullWeight
                dot.velocityY += Double(touch.pendingDelta.dy) * configuration.dragVelocityCoupling * pullWeight
            }
        }
    }

    func accumulatePulseInfluence(
        restPosition: CGPoint,
        targetEnergy: inout Double,
        targetOffsetX: inout Double,
        targetOffsetY: inout Double
    ) {
        for pulse in pulses {
            let progress = pulse.elapsed / configuration.pulseDuration
            let ringRadius = CGFloat(progress) * configuration.pulseMaxRadius
            let deltaX = restPosition.x - pulse.origin.x
            let deltaY = restPosition.y - pulse.origin.y
            let distanceFromOrigin = hypot(deltaX, deltaY)
            let ringDistance = abs(distanceFromOrigin - ringRadius)
            guard ringDistance < configuration.pulseBandWidth else {
                continue
            }
            let band = Self.radialFalloff(distance: ringDistance, radius: configuration.pulseBandWidth)
            let envelope = sin(progress * .pi)
            targetEnergy = min(1.0, targetEnergy + band * envelope * configuration.pulseEnergyBoost)
            if !isReducedMotion, distanceFromOrigin > 0.001 {
                let push = band * envelope * configuration.pulseDisplacementPush
                targetOffsetX += Double(deltaX / distanceFromOrigin) * push
                targetOffsetY += Double(deltaY / distanceFromOrigin) * push
            }
        }
    }

    func updateDotEnergy(_ dot: inout DotState, targetEnergy: Double, params: StepParameters) {
        if targetEnergy > dot.energy {
            dot.energy += (targetEnergy - dot.energy) * params.attackFactor
        } else {
            dot.energy = targetEnergy + (dot.energy - targetEnergy) * params.decayFactor
        }
        if targetEnergy == 0, dot.energy < configuration.minimumVisibleEnergy {
            dot.energy = 0
        }
    }

    func updateDotDisplacement(
        _ dot: inout DotState,
        targetX: Double,
        targetY: Double,
        params: StepParameters
    ) {
        guard !isReducedMotion else {
            dot.offsetX = 0
            dot.offsetY = 0
            dot.velocityX = 0
            dot.velocityY = 0
            return
        }
        guard !dot.isDisplacementAtRest || targetX != 0 || targetY != 0 else {
            return
        }
        Self.saturateOffset(&dot.offsetX, &dot.offsetY, limit: params.maxDisplacement)
        for _ in 0 ..< params.substeps {
            let accelX = -params.stiffness * (dot.offsetX - targetX) - params.damping * dot.velocityX
            let accelY = -params.stiffness * (dot.offsetY - targetY) - params.damping * dot.velocityY
            dot.velocityX += accelX * params.subDt
            dot.velocityY += accelY * params.subDt
            dot.offsetX += dot.velocityX * params.subDt
            dot.offsetY += dot.velocityY * params.subDt
        }
        Self.saturateOffset(&dot.offsetX, &dot.offsetY, limit: params.maxDisplacement)
        if targetX == 0,
           targetY == 0,
           hypot(dot.offsetX, dot.offsetY) < 0.03,
           hypot(dot.velocityX, dot.velocityY) < 0.25 {
            dot.offsetX = 0
            dot.offsetY = 0
            dot.velocityX = 0
            dot.velocityY = 0
        }
    }

    func liveVisibleDots() -> [TrackpadDotSample] {
        let minimum = configuration.minimumVisibleEnergy
        var samples: [TrackpadDotSample] = []
        for dot in dots where dot.energy >= minimum {
            samples.append(
                Self.makeSample(
                    restPosition: dot.restPosition,
                    offsetX: dot.offsetX,
                    offsetY: dot.offsetY,
                    energy: dot.energy
                )
            )
        }
        return samples
    }

    func previewVisibleDots(around point: CGPoint) -> [TrackpadDotSample] {
        let radius = configuration.influenceRadius
        let minimum = configuration.minimumVisibleEnergy
        var samples: [TrackpadDotSample] = []
        for dot in dots {
            let deltaX = dot.restPosition.x - point.x
            let deltaY = dot.restPosition.y - point.y
            let distance = hypot(deltaX, deltaY)
            guard distance < radius else {
                continue
            }
            let energy = Self.radialFalloff(distance: distance, radius: radius)
            guard energy >= minimum else {
                continue
            }
            var offsetX = 0.0
            var offsetY = 0.0
            if !isReducedMotion, distance > 0.001 {
                let normalized = Double(distance / radius)
                let lens = configuration.pressLensStrength * normalized * (1.0 - normalized * normalized)
                offsetX = Double(deltaX / distance) * lens
                offsetY = Double(deltaY / distance) * lens
            }
            samples.append(
                Self.makeSample(
                    restPosition: dot.restPosition,
                    offsetX: offsetX,
                    offsetY: offsetY,
                    energy: energy
                )
            )
        }
        return samples
    }

    static func makeSample(
        restPosition: CGPoint,
        offsetX: Double,
        offsetY: Double,
        energy: Double
    ) -> TrackpadDotSample {
        let clamped = min(1.0, max(0.0, energy))
        let opacity = min(1.0, pow(clamped, 0.92) * 0.92)
        let scale = 0.28 + 0.72 * pow(clamped, 0.75)
        return TrackpadDotSample(
            restPosition: restPosition,
            position: CGPoint(x: restPosition.x + CGFloat(offsetX), y: restPosition.y + CGFloat(offsetY)),
            opacity: opacity,
            scale: scale
        )
    }

    static func radialFalloff(distance: CGFloat, radius: CGFloat) -> Double {
        guard radius > 0, distance < radius else {
            return 0
        }
        let normalized = Double(distance / radius)
        let term = 1.0 - normalized * normalized
        return term * term
    }

    static func distanceToSegment(point: CGPoint, start: CGPoint, end: CGPoint) -> CGFloat {
        let segmentX = end.x - start.x
        let segmentY = end.y - start.y
        let lengthSquared = segmentX * segmentX + segmentY * segmentY
        guard lengthSquared > 0.0001 else {
            return hypot(point.x - end.x, point.y - end.y)
        }
        let projection = ((point.x - start.x) * segmentX + (point.y - start.y) * segmentY) / lengthSquared
        let clamped = max(0, min(1, projection))
        let nearestX = start.x + clamped * segmentX
        let nearestY = start.y + clamped * segmentY
        return hypot(point.x - nearestX, point.y - nearestY)
    }

    static func saturateOffset(_ offsetX: inout Double, _ offsetY: inout Double, limit: Double) {
        guard limit > 0 else {
            offsetX = 0
            offsetY = 0
            return
        }
        let magnitude = hypot(offsetX, offsetY)
        guard magnitude > 0.0001 else {
            return
        }
        let bounded = limit * tanh(magnitude / limit)
        let ratio = bounded / magnitude
        offsetX *= ratio
        offsetY *= ratio
    }
}
