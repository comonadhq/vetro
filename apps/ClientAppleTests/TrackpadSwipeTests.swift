import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Trackpad Three- and Four-Finger Swipes")
struct TrackpadSwipeTests {
    @Test("Pending swipe restarts from the new centroid on finger change [control:swipe-restarts-on-finger-change]")
    func pendingSwipeRestartsOnFingerChange() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = CGSize(width: 400, height: 400)

        let threeAtStart = [
            TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 100)),
            TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 100))
        ]
        let fourthFarAway = TrackpadTouchSample(id: 4, location: CGPoint(x: 140, y: 300))

        _ = engine.touchesBegan(threeAtStart, at: 1.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesBegan([fourthFarAway], at: 1.02, surfaceSize: surface, cursor: &cursor)

        let fourMovedOnePoint = [
            TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 101)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 101)),
            TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 101)),
            TrackpadTouchSample(id: 4, location: CGPoint(x: 140, y: 301))
        ]
        let afterFourthLanding = engine.touchesMoved(fourMovedOnePoint, at: 1.04, surfaceSize: surface, cursor: &cursor)
        #expect(afterFourthLanding.events.isEmpty)
        #expect(afterFourthLanding.haptic == nil)

        _ = engine.touchesEnded(fourMovedOnePoint, at: 1.08, surfaceSize: surface, cursor: &cursor)

        let fourAtStart = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 100)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 100)),
            TrackpadTouchSample(id: 14, location: CGPoint(x: 140, y: 300))
        ]
        _ = engine.touchesBegan(fourAtStart, at: 2.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesEnded([fourAtStart[3]], at: 2.02, surfaceSize: surface, cursor: &cursor)

        let threeMovedOnePoint = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 99)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 99)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 99))
        ]
        let afterFourthLift = engine.touchesMoved(threeMovedOnePoint, at: 2.04, surfaceSize: surface, cursor: &cursor)
        #expect(afterFourthLift.events.isEmpty)
        #expect(afterFourthLift.haptic == nil)

        let threeMovedSixtyFour = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 36)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 36)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 36))
        ]
        let committed = engine.touchesMoved(threeMovedSixtyFour, at: 2.08, surfaceSize: surface, cursor: &cursor)
        #expect(committed.events == [.systemAction(.missionControl)])
        #expect(committed.haptic == nil)

        let followUpMove = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 0)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 0)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 0))
        ]
        let afterCommit = engine.touchesMoved(followUpMove, at: 2.12, surfaceSize: surface, cursor: &cursor)
        #expect(afterCommit.events.isEmpty)
        #expect(afterCommit.haptic == nil)
    }

    struct SwipeDirectionCase: Sendable {
        let fingerCount: Int
        let dx: CGFloat
        let dy: CGFloat
        let expected: SystemAction?
    }

    private static let swipeDirectionCases: [SwipeDirectionCase] = [
        SwipeDirectionCase(fingerCount: 3, dx: 0, dy: 64, expected: .appExpose),
        SwipeDirectionCase(fingerCount: 3, dx: 0, dy: -64, expected: .missionControl),
        SwipeDirectionCase(fingerCount: 3, dx: -64, dy: 0, expected: .spaceRight),
        SwipeDirectionCase(fingerCount: 3, dx: 64, dy: 0, expected: .spaceLeft),
        SwipeDirectionCase(fingerCount: 4, dx: 0, dy: -64, expected: .showApps),
        SwipeDirectionCase(fingerCount: 4, dx: 0, dy: 64, expected: .showDesktop),
        SwipeDirectionCase(fingerCount: 4, dx: -64, dy: 0, expected: .spaceRight),
        SwipeDirectionCase(fingerCount: 4, dx: 64, dy: 0, expected: .spaceLeft),
        SwipeDirectionCase(fingerCount: 5, dx: 0, dy: 64, expected: nil)
    ]

    @Test(
        "Three- and four-finger swipes map each direction to one action [control:swipe-maps-each-direction]",
        arguments: Self.swipeDirectionCases
    )
    func swipesMapEachDirectionToExpectedAction(swipeCase: SwipeDirectionCase) {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = CGSize(width: 400, height: 400)

        let startSamples = (0 ..< swipeCase.fingerCount).map { index in
            TrackpadTouchSample(id: index + 1, location: CGPoint(x: 100 + CGFloat(index * 30), y: 150))
        }
        let movedSamples = startSamples.map { sample in
            TrackpadTouchSample(
                id: sample.id,
                location: CGPoint(x: sample.location.x + swipeCase.dx, y: sample.location.y + swipeCase.dy)
            )
        }
        let secondMoveSamples = movedSamples.map { sample in
            TrackpadTouchSample(
                id: sample.id,
                location: CGPoint(x: sample.location.x + swipeCase.dx, y: sample.location.y + swipeCase.dy)
            )
        }

        _ = engine.touchesBegan(startSamples, at: 1.0, surfaceSize: surface, cursor: &cursor)
        let firstMove = engine.touchesMoved(movedSamples, at: 1.05, surfaceSize: surface, cursor: &cursor)
        let expectedEvents: [InputEvent] = swipeCase.expected.map { [.systemAction($0)] } ?? []
        #expect(firstMove.events == expectedEvents)
        #expect(firstMove.haptic == nil)
        #expect(firstMove.events.contains(.systemAction(.appSwitcher)) == false)

        let secondMove = engine.touchesMoved(secondMoveSamples, at: 1.1, surfaceSize: surface, cursor: &cursor)
        #expect(secondMove.events.isEmpty)
        #expect(secondMove.haptic == nil)

        _ = engine.touchesEnded(secondMoveSamples, at: 1.15, surfaceSize: surface, cursor: &cursor)
    }

    @Test(
        "Staggered finger landing promotes to swipe and cancels scroll [control:swipe-staggered-landing]"
    )
    func staggeredFingerLandingPromotesToSwipeAndCancelsActiveScroll() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 400)

        let f1Start = TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 200))
        _ = engine.touchesBegan([f1Start], at: 1.0, surfaceSize: surface, cursor: &cursor)
        let f1Moved = TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 184))
        _ = engine.touchesMoved([f1Moved], at: 1.02, surfaceSize: surface, cursor: &cursor)
        #expect(engine.mode == .singleFingerMove)

        let f2 = TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 184))
        let f3 = TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 184))
        _ = engine.touchesBegan([f2], at: 1.03, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesBegan([f3], at: 1.05, surfaceSize: surface, cursor: &cursor)

        let swipeUp = [
            TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 120)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 120)),
            TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 120))
        ]
        let promotedMissionControl = engine.touchesMoved(swipeUp, at: 1.10, surfaceSize: surface, cursor: &cursor)
        #expect(promotedMissionControl.events == [.systemAction(.missionControl)])
        _ = engine.touchesEnded(swipeUp, at: 1.14, surfaceSize: surface, cursor: &cursor)

        let s1 = TrackpadTouchSample(id: 11, location: CGPoint(x: 140, y: 200))
        let s2 = TrackpadTouchSample(id: 12, location: CGPoint(x: 180, y: 200))
        _ = engine.touchesBegan([s1, s2], at: 2.0, surfaceSize: surface, cursor: &cursor)
        let scrollMoved = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 120, y: 200)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 160, y: 200))
        ]
        let beganScroll = engine.touchesMoved(scrollMoved, at: 2.02, surfaceSize: surface, cursor: &cursor)
        #expect(beganScroll.events == [.scroll(deltaX: -20, deltaY: 0, isPrecise: true, phase: .active(.began))])
        #expect(engine.mode == .twoFingerScroll)

        let s3 = TrackpadTouchSample(id: 13, location: CGPoint(x: 200, y: 200))
        let s4 = TrackpadTouchSample(id: 14, location: CGPoint(x: 240, y: 200))
        let promotedFromScroll = engine.touchesBegan([s3, s4], at: 2.04, surfaceSize: surface, cursor: &cursor)
        #expect(promotedFromScroll.events == [
            .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled))
        ])

        let fourLeft = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 56, y: 200)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 96, y: 200)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 136, y: 200)),
            TrackpadTouchSample(id: 14, location: CGPoint(x: 176, y: 200))
        ]
        let fourSpaceRight = engine.touchesMoved(fourLeft, at: 2.09, surfaceSize: surface, cursor: &cursor)
        #expect(fourSpaceRight.events == [.systemAction(.spaceRight)])
        _ = engine.touchesEnded(fourLeft, at: 2.12, surfaceSize: surface, cursor: &cursor)

        let p1 = TrackpadTouchSample(id: 21, location: CGPoint(x: 100, y: 150))
        let p2 = TrackpadTouchSample(id: 22, location: CGPoint(x: 140, y: 150))
        _ = engine.touchesBegan([p1, p2], at: 3.0, surfaceSize: surface, cursor: &cursor)
        let pinchSpread = engine.touchesMoved(
            [
                TrackpadTouchSample(id: 21, location: CGPoint(x: 100, y: 150)),
                TrackpadTouchSample(id: 22, location: CGPoint(x: 170, y: 150))
            ],
            at: 3.04,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(pinchSpread.events.isEmpty)
        #expect(engine.mode != .twoFingerScroll)
    }

    @Test("Early trackpad drag promotes to swipe and releases left button")
    func earlyTrackpadDragPromotesToSwipe() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 400)

        let a1 = TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 200))
        _ = engine.touchesBegan([a1], at: 10.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.evaluateHoldTimer(at: 10.4, cursor: &cursor)
        let d1 = TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 200))
        _ = engine.touchesBegan([d1], at: 10.42, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesMoved(
            [TrackpadTouchSample(id: 2, location: CGPoint(x: 146, y: 200))],
            at: 10.44,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(engine.isDragging)

        let promoted = engine.touchesBegan(
            [TrackpadTouchSample(id: 3, location: CGPoint(x: 186, y: 200))],
            at: 10.50,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(engine.isDragging == false)
        #expect(promoted.events.contains {
            if case .pointerButton(.left, false, _, _) = $0 { return true }
            return false
        })
        let swipe = engine.touchesMoved(
            [
                TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 132)),
                TrackpadTouchSample(id: 2, location: CGPoint(x: 146, y: 132)),
                TrackpadTouchSample(id: 3, location: CGPoint(x: 186, y: 132))
            ],
            at: 10.55,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(swipe.events == [.systemAction(.missionControl)])
    }

    @Test("Long trackpad drag stays intact when a third finger touches down")
    func longTrackpadDragStaysIntact() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 400)

        let a2 = TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 200))
        _ = engine.touchesBegan([a2], at: 20.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.evaluateHoldTimer(at: 20.4, cursor: &cursor)
        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 200))],
            at: 20.42,
            surfaceSize: surface,
            cursor: &cursor
        )
        _ = engine.touchesMoved(
            [TrackpadTouchSample(id: 12, location: CGPoint(x: 146, y: 200))],
            at: 20.44,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(engine.isDragging)
        let lateThird = engine.touchesBegan(
            [TrackpadTouchSample(id: 13, location: CGPoint(x: 186, y: 200))],
            at: 20.75,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(engine.isDragging)
        #expect(lateThird.events.isEmpty)
    }
}
