import CoreProtocol
import Foundation
#if os(macOS)
    import AppKit
#endif

public struct ClickTiming: Sendable {
    let now: @Sendable () -> TimeInterval
    let doubleClickInterval: @Sendable () -> TimeInterval

    public init(
        now: @escaping @Sendable () -> TimeInterval,
        doubleClickInterval: @escaping @Sendable () -> TimeInterval
    ) {
        self.now = now
        self.doubleClickInterval = doubleClickInterval
    }

    public static let system = Self(
        now: { ProcessInfo.processInfo.systemUptime },
        doubleClickInterval: {
            #if os(macOS)
                NSEvent.doubleClickInterval
            #else
                0.5
            #endif
        }
    )
}

struct ClickCounter {
    private static let maxDistance = 5.0

    private struct Press {
        let click: MouseButtonInjection
        let time: TimeInterval
        let count: Int
    }

    private var lastPress: Press?

    mutating func forget() {
        lastPress = nil
    }

    mutating func counted(_ action: InjectedHIDAction, timing: ClickTiming) -> InjectedHIDAction {
        if case let .pen(.down(point, _), modifiers) = action {
            let click = MouseButtonInjection(button: .left, isDown: true, x: point.x, y: point.y)
            return .pen(.down(point, clickCount: registerPress(click, timing: timing)), modifiers: modifiers)
        }
        if case let .pen(.up(point, _), modifiers) = action {
            return .pen(.up(point, clickCount: releaseCount(for: .left)), modifiers: modifiers)
        }
        guard case let .mouseButton(click) = action else {
            return action
        }
        let count = click.isDown ? registerPress(click, timing: timing) : releaseCount(for: click.button)
        return .mouseButton(
            button: click.button,
            isDown: click.isDown,
            x: click.x,
            y: click.y,
            modifiers: click.modifiers,
            clickCount: count
        )
    }

    private mutating func registerPress(_ click: MouseButtonInjection, timing: ClickTiming) -> Int {
        let time = timing.now()
        let previous = lastPress.flatMap { last in
            last.click.button == click.button
                && time - last.time <= timing.doubleClickInterval()
                && hypot(click.x - last.click.x, click.y - last.click.y) <= Self.maxDistance
                ? last.count
                : nil
        }
        let count = (previous ?? 0) + 1
        lastPress = Press(click: click, time: time, count: count)
        return count
    }

    private func releaseCount(for button: MouseButton) -> Int {
        guard let lastPress, lastPress.click.button == button else {
            return 1
        }
        return lastPress.count
    }
}
