import CoreProtocol
import Foundation
import InputEngine
import Synchronization
import Testing
#if os(macOS)
    import CoreGraphics
#endif

@Suite("The Mac counts clicks the way a real mouse does")
struct DoubleClickTests {
    private struct Click {
        var button: MouseButton = .left
        let atSeconds: TimeInterval
        var x: Float = 0.5
    }

    @Test(
        "Fast clicks in one place count up, and a late or distant click starts again [control:host-click-count]",
        arguments: [
            ([Click(atSeconds: 0), Click(atSeconds: 0.2), Click(atSeconds: 0.4)], [1, 1, 2, 2, 3, 3]),
            ([Click(atSeconds: 0), Click(atSeconds: 0.5)], [1, 1, 2, 2]),
            ([Click(atSeconds: 0), Click(atSeconds: 0.51)], [1, 1, 1, 1]),
            ([Click(atSeconds: 0), Click(atSeconds: 0.2, x: 0.504)], [1, 1, 2, 2]),
            ([Click(atSeconds: 0), Click(atSeconds: 0.2, x: 0.506)], [1, 1, 1, 1]),
            ([Click(atSeconds: 0), Click(button: .right, atSeconds: 0.2)], [1, 1, 1, 1])
        ]
    )
    private func clickCounts(clicks: [Click], expected: [Int]) async throws {
        let injector = ClickCountRecorder()
        let clock = ManualClock()
        let engine = InputEngine(
            injector: injector,
            permissionChecker: AlwaysTrusted(),
            sessionSecurityChecker: UnlockedInputSecurityChecker(),
            displayBounds: DisplayBounds(originX: 0, originY: 0, width: 1000, height: 1000),
            clickTiming: ClickTiming(now: { clock.seconds }, doubleClickInterval: { 0.5 })
        )
        let phase = SessionPhase.active(peerID: "c1", inputEnabled: true, activeDisplayID: 1)
        for click in clicks {
            clock.set(click.atSeconds)
            for isDown in [true, false] {
                try await engine.handleInput(
                    .pointerButton(button: click.button, isDown: isDown, normalizedX: click.x, normalizedY: 0.5),
                    sessionPhase: phase
                )
            }
        }
        #expect(injector.counts() == expected)
    }

    #if os(macOS)
        @Test("The posted event carries the click count, so Finder opens a file on a double click")
        func postedEventCarriesTheClickCount() throws {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(CGEventInjector.makeMouseEvent(
                    source: nil,
                    type: type,
                    button: .left,
                    point: GlobalPointerPoint(x: 10, y: 10),
                    clickCount: 2
                ))
                #expect(event.getIntegerValueField(.mouseEventClickState) == 2)
            }
        }
    #endif
}

private final class ManualClock: Sendable {
    private let value = Mutex<TimeInterval>(0)

    var seconds: TimeInterval {
        value.withLock { $0 }
    }

    func set(_ seconds: TimeInterval) {
        value.withLock { $0 = seconds }
    }
}

private struct AlwaysTrusted: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

private final class ClickCountRecorder: HIDEventInjector, Sendable {
    private let recorded = Mutex<[Int]>([])

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        if case let .mouseButton(click) = action {
            recorded.withLock { $0.append(click.clickCount) }
        }
    }

    func counts() -> [Int] {
        recorded.withLock { $0 }
    }
}
