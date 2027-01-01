import SwiftUI

enum KitMotion: CaseIterable, Sendable {
    case quick
    case settle
    case follow

    static let curve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.16, y: 1),
        endControlPoint: UnitPoint(x: 0.3, y: 1)
    )

    var duration: TimeInterval {
        switch self {
        case .quick: 0.18
        case .settle: 0.52
        case .follow: 0.3
        }
    }

    func animation(in optics: VetroOpticalPolicy) -> Animation? {
        switch (self, optics.motion) {
        case (_, .still), (.settle, .reduced): nil
        case (.quick, _), (.settle, .full): .timingCurve(Self.curve, duration: duration)
        case (.follow, _): .spring(duration: duration)
        }
    }
}

extension KitMotion {
    func animation(reduceMotion: Bool) -> Animation? {
        animation(in: VetroOpticalPolicy(reduceMotion: reduceMotion))
    }
}

extension View {
    func kitAnimation(_ motion: KitMotion, value: some Equatable) -> some View {
        modifier(KitAnimation(motion: motion, value: value))
    }
}

private struct KitAnimation<Value: Equatable>: ViewModifier {
    let motion: KitMotion
    let value: Value
    @Environment(\.vetroOptics) private var optics

    func body(content: Content) -> some View {
        content.animation(motion.animation(in: optics), value: value)
    }
}
