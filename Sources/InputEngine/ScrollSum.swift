import CoreProtocol

struct ScrollSum: Equatable, Sendable {
    private var restX = 0.0
    private var restY = 0.0

    mutating func wholeStep(deltaX: Float, deltaY: Float, phase: ScrollGesturePhase) -> (x: Double, y: Double) {
        if phase == .active(.began) {
            self = Self()
        }
        return (x: Self.whole(&restX, adding: deltaX), y: Self.whole(&restY, adding: deltaY))
    }

    private static func whole(_ rest: inout Double, adding delta: Float) -> Double {
        let total = rest + Double(delta)
        let whole = total.rounded(.toNearestOrEven)
        rest = total - whole
        return whole
    }
}
