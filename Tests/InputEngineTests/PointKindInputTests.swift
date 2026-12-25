import CoreProtocol
import Testing
@testable import InputEngine

@Suite("One Finger Leaves No Open Scroll")
struct PointKindInputTests {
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
}
