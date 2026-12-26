import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import InputEngine

@Suite("One Finger Leaves No Open Scroll and No Old Click")
struct PointKindInputTests {
    private enum ForgottenSession {
        case none, own, other
    }

    private static func step(_ phase: ScrollGesturePhase) -> InputEvent {
        .scroll(deltaX: 0, deltaY: 4, isPrecise: true, phase: phase)
    }

    @Test(
        "A stop closes an open scroll one time, and the rest of it is dropped [control:host-scroll-closed]",
        arguments: [
            ([ScrollGesturePhase.active(.began), .active(.changed)], ScrollGesturePhase?.some(.active(.cancelled))),
            ([.active(.began), .active(.ended), .momentum(.began), .momentum(.changed)], .momentum(.ended)),
            ([.active(.began), .active(.ended)], nil),
            ([.active(.began), .active(.cancelled)], nil),
            ([.momentum(.began), .momentum(.ended)], nil),
            ([.none], nil),
            ([.active(.changed)], nil),
            ([], nil)
        ]
    )
    func stopClosesAnOpenScroll(phases: [ScrollGesturePhase], end: ScrollGesturePhase?) {
        var tracker = HeldInputTracker()
        for phase in phases {
            #expect(tracker.translate(Self.step(phase), mappedPoint: nil).count == 1)
        }
        #expect(tracker.hasHeldInputs == (end != nil))
        let closing = end.map { ScrollInjection(deltaX: 0, deltaY: 0, isPrecise: true, phase: $0) }
        #expect(tracker.releaseAllActions() == [closing].compactMap(\.self).map(InjectedHIDAction.scroll))
        #expect(!tracker.hasHeldInputs)
        #expect(tracker.releaseAllActions().isEmpty)

        for late in [ScrollGesturePhase.active(.changed), .active(.ended), .momentum(.began), .momentum(.changed)] {
            #expect(tracker.translate(Self.step(late), mappedPoint: nil).isEmpty == (end != nil))
        }
        #expect(tracker.translate(Self.step(.none), mappedPoint: nil).count == 1)
        #expect(tracker.translate(Self.step(.active(.began)), mappedPoint: nil).count == 1)
        #expect(tracker.translate(Self.step(.active(.changed)), mappedPoint: nil).count == 1)
    }

    @Test("A new click counts from 1 also after a fast tap [control:content-word-count]")
    func newClickCountsFromOne() async throws {
        for (forgottenSession, counts) in [
            (ForgottenSession.none, [1, 2, 3]), (.own, [1, 1, 2]), (.other, [1, 2, 3])
        ] {
            let recorder = CountRecorder()
            let engine = InputEngine(
                injector: recorder,
                permissionChecker: Trusted(),
                sessionSecurityChecker: UnlockedInputSecurityChecker(),
                displayBounds: DisplayBounds(originX: 0, originY: 0, width: 100, height: 100),
                clickTiming: ClickTiming(now: { 1 }, doubleClickInterval: { 5 })
            )
            let sessionID = UUID()
            await engine.activateSession(sessionID, inputEnabled: true)
            for press in 0 ..< 3 {
                if press == 1, forgottenSession != .none {
                    await engine.forgetLastClick(sessionID: forgottenSession == .own ? sessionID : UUID())
                }
                for isDown in [true, false] {
                    try await engine.handleInput(
                        .pointerButton(button: .left, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5),
                        sessionID: sessionID,
                        sessionPhase: .active(peerID: "iPad", inputEnabled: true, activeDisplayID: 1)
                    )
                }
            }
            #expect(recorder.pressCounts == counts)
        }
    }
}

private struct Trusted: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool {
        true
    }
}

private final class CountRecorder: HIDEventInjector, Sendable {
    private let counts = Mutex<[Int]>([])

    var pressCounts: [Int] {
        counts.withLock { $0 }
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        if case let .mouseButton(click) = action, click.isDown {
            counts.withLock { $0.append(click.clickCount) }
        }
    }
}
