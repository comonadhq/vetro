import CoreProtocol
import Foundation

public extension InputEngine {
    func drawLocalStroke(
        _ path: [CGPoint],
        in bundleID: String,
        while allowed: @Sendable () -> Bool,
        contains: @Sendable (CGPoint) -> Bool
    ) -> AskEnd {
        guard !hasHeldInputs, (2 ... 96).contains(path.count),
              path.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .changed }
        let ready = performLocalAction(
            in: bundleID,
            while: allowed,
            unless: { path.allSatisfy { allowed() && contains($0) } ? nil : .changed },
            { .done }
        )
        guard ready == .done else { return ready }
        var held: CGPoint?
        var outcome = AskEnd.done
        for point in path {
            let event = held == nil
                ? InjectedHIDAction.mouseButton(button: .left, isDown: true, x: point.x, y: point.y)
                : .mouseDragged(button: .left, x: point.x, y: point.y)
            let sink = injector
            outcome = performLocalAction(
                in: bundleID,
                while: allowed,
                unless: { contains(point) ? nil : .changed },
                {
                    do { try sink.inject(event) } catch { return .unconfirmed }
                    return .done
                }
            )
            guard outcome == .done else { break }
            injectedActionCount += 1
            held = point
        }
        guard let held else { return outcome }
        pendingReleaseActions.append(.mouseButton(button: .left, isDown: false, x: held.x, y: held.y))
        guard deliverPendingReleases(), outcome == .done else { return .unconfirmed }
        return .done
    }
}
