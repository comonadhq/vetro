import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("One finger does what the thing under it needs")
struct ContentTouchEngineTests {
    private let s = CGPoint(x: 200, y: 100)

    @Test("A page, a list and text scroll under one finger, with a coast [control:content-scroll-table]", arguments: [
        PointKind.unknown, .page, .text, .selected
    ])
    func pageScrolls(kind: PointKind) throws {
        var lab = ContentTouchLab()
        lab.down(s)
        #expect(lab.last.question == KindQuestion(number: 2, point: CGPoint(x: 0.5, y: 100.0 / 225)))
        lab.answer(kind, at: 10.01)
        lab.move(CGPoint(x: 200, y: 90), at: 10.02)
        #expect(lab.events.isEmpty)
        lab.move(CGPoint(x: 200, y: 85), at: 10.03)
        lab.move(CGPoint(x: 200, y: 65), at: 10.04)
        lab.up(CGPoint(x: 200, y: 65), at: 10.05)
        #expect(lab.events == [
            .move(200, 100), .scroll(0, -20, .began), .scroll(0, -80, .changed), .scroll(0, 0, .ended)
        ])
        #expect(try #require(lab.last.momentumCoast).velocityY < -180)
        #expect(lab.engine.mode == .idle)
        #expect(lab.newClicks == 0)
    }

    @Test("The scroll follows the finger at each zoom, with no lost point [control:content-scroll-scale]", arguments: [
        1.0, 3, 8
    ])
    func scrollFollowsTheFinger(zoom: CGFloat) throws {
        var lab = ContentTouchLab()
        let display = try DisplaySurfaceInfo(
            displayID: 1, isVirtual: false, aspect: nil, width: 1512, height: 982, scaleFactor: 2
        )
        let window = try WindowSurfaceInfo(
            identity: WindowIdentity(windowID: 1, ownerPID: 2, catalogRevision: 1),
            title: "Notes",
            applicationName: "Notes",
            width: 3024,
            height: 1964,
            scaleFactor: 2
        )
        let ofWindow = ScrollSteps(
            surface: .window(window),
            videoSize: ContentTouchLab.video,
            containerSize: ContentTouchLab.size,
            zoomScale: zoom
        )
        lab.start.steps = ScrollSteps(
            surface: .display(display),
            videoSize: ContentTouchLab.video,
            containerSize: ContentTouchLab.size,
            zoomScale: zoom
        )
        #expect(ofWindow == lab.start.steps)
        lab.down(s)
        lab.answer(.page, at: 10.01)
        lab.move(CGPoint(x: 200, y: 110), at: 10.02)
        for step in 1 ... 90 {
            lab.move(CGPoint(x: 200, y: 110 + CGFloat(step)), at: 10.02 + Double(step) / 120)
        }
        let way = lab.events.reduce(Float(0)) { sum, event in
            if case let .scroll(_, deltaY, _, _) = event { sum + deltaY } else { sum }
        }
        #expect(abs(CGFloat(way) - 90 * 1512 / (400 * zoom)) < 1)
        #expect(!lab.events.contains(.scroll(0, 0, .changed)))
    }

    @Test("The coast moves the page in whole Mac points [control:content-coast-scale]")
    func coastMovesInMacPoints() throws {
        var lab = ContentTouchLab()
        lab.down(s)
        lab.answer(.page, at: 10.01)
        lab.move(CGPoint(x: 200, y: 120), at: 10.02)
        lab.move(CGPoint(x: 200, y: 140), at: 10.04)
        lab.up(CGPoint(x: 200, y: 140), at: 10.04)
        var coast = try #require(lab.last.momentumCoast)
        #expect(abs(coast.velocityY - 1000) < 0.01)
        #expect(coast.stepMomentum(dt: 0.01) == .scroll(
            deltaX: 0, deltaY: 39, isPrecise: true, phase: .momentum(.began)
        ))
        var way: Float = 39
        while let event = coast.stepMomentum(dt: 0.01), case let .scroll(_, deltaY, _, _) = event {
            #expect(deltaY == deltaY.rounded())
            way += deltaY
        }
        #expect(abs(way - 4 * (1000 - 24) / 3.2) < 20)
    }

    @Test("The first step does not jump, and it holds the way of a wait [control:content-scroll-start]")
    func firstStepDoesNotJump() {
        var lab = ContentTouchLab()
        lab.down(s)
        lab.move(CGPoint(x: 200, y: 110.5), at: 10.02)
        lab.move(CGPoint(x: 200, y: 130), at: 10.04)
        #expect(lab.events.isEmpty)
        lab.answer(.page, at: 10.045)
        #expect(lab.takeEvents() == [.move(200, 100), .scroll(0, 80, .began)])

        var quick = ContentTouchLab()
        quick.down(s)
        quick.move(CGPoint(x: 200, y: 130), at: 10.02)
        quick.up(CGPoint(x: 200, y: 140), at: 10.03)
        #expect(quick.events == [.move(200, 100), .scroll(0, 120, .began), .scroll(0, 0, .ended)])
        #expect(quick.last.momentumCoast != nil)
    }

    @Test("A title, a slider or a canvas moves from the start point [control:content-move-table]", arguments: [
        PointKind.handle, .movable
    ])
    func thingMoves(kind: PointKind) {
        var lab = ContentTouchLab()
        lab.down(s)
        lab.answer(kind, at: 10.01)
        lab.move(CGPoint(x: 210, y: 100), at: 10.02)
        #expect(lab.events.isEmpty)
        lab.move(CGPoint(x: 211, y: 100), at: 10.03)
        lab.move(CGPoint(x: 240, y: 120), at: 10.04)
        lab.up(CGPoint(x: 240, y: 120), at: 10.05)
        #expect(lab.events == [
            .move(200, 100), .left(true, 200, 100), .move(211, 100), .move(240, 120), .left(false, 240, 120)
        ])
        #expect(lab.newClicks == 1)
        #expect(!lab.cursor.isDragging)
    }

    @Test("A late answer turns a scroll into a move only for a title or a divider [control:content-late-handle]")
    func lateAnswerMovesOnlyAHandle() {
        for (kind, time, moves) in [
            (PointKind.handle, 10.5, true), (.handle, 10.51, false), (.movable, 10.1, false), (.text, 10.1, false)
        ] {
            var lab = ContentTouchLab()
            lab.down(s)
            lab.move(CGPoint(x: 200, y: 120), at: 10.06)
            #expect(lab.takeEvents() == [.move(200, 100), .scroll(0, 40, .began)])
            lab.answer(kind, at: time)
            #expect(lab.takeEvents() == (moves ? [
                .scroll(0, 0, .cancelled), .move(200, 100), .left(true, 200, 100), .move(200, 120)
            ] : []))
            lab.move(CGPoint(x: 200, y: 130), at: time + 0.01)
            #expect(lab.takeEvents() == [moves ? .move(200, 130) : .scroll(0, 40, .changed)])
        }
    }

    @Test("A hold and a lift open the menu, and a hold and a slide move [control:content-hold-menu]", arguments: [
        PointKind?.none, .unknown, .page, .selected, .handle, .movable
    ])
    func holdOpensTheMenu(kind: PointKind?) {
        for slides in [false, true] {
            var lab = ContentTouchLab()
            lab.down(s)
            if let kind {
                lab.answer(kind, at: 10.02)
            }
            lab.wait(until: 10.499)
            #expect(lab.engine.hold == nil)
            lab.wait(until: 10.5)
            #expect(lab.engine.hold == PictureHold(number: 2, point: s, selectsText: false))
            #expect(lab.events.isEmpty)
            if slides {
                lab.move(CGPoint(x: 210, y: 100), at: 10.6)
                #expect(lab.events.isEmpty)
                lab.move(CGPoint(x: 220, y: 100), at: 10.7)
                #expect(lab.engine.hold == nil)
                lab.up(CGPoint(x: 220, y: 100), at: 10.8)
                #expect(lab.events == [
                    .move(200, 100), .left(true, 200, 100), .move(220, 100), .left(false, 220, 100)
                ])
            } else {
                lab.up(s, at: 11)
                #expect(lab.events == [.move(200, 100), .right(true, 200, 100), .right(false, 200, 100)])
            }
            #expect(lab.newClicks == (slides ? 1 : 0))
        }
    }

    @Test("A late timer loses no hold, and a lift before 0.5 s is a tap [control:content-hold-late-timer]")
    func lateTimerLosesNoHold() {
        for (time, isTap) in [(10.499, true), (10.5, false), (10.9, false)] {
            var lab = ContentTouchLab()
            lab.down(s)
            lab.up(s, at: time)
            #expect(lab.events == (isTap
                    ? [.move(200, 100), .left(true, 200, 100), .left(false, 200, 100)]
                    : [.move(200, 100), .right(true, 200, 100), .right(false, 200, 100)]))
        }
        var late = ContentTouchLab()
        late.down(s)
        late.move(CGPoint(x: 230, y: 100), at: 10.7)
        #expect(late.events == [.move(200, 100), .left(true, 200, 100), .move(230, 100)])

        var joined = ContentTouchLab()
        joined.down(s)
        joined.answer(.text, at: 10.1)
        joined.down(CGPoint(x: 260, y: 100), id: 2, at: 10.7)
        #expect(joined.newClicks == 1)
    }

    @Test("A hold in a text field selects the word, and a slide extends it [control:content-word]")
    func holdSelectsTheWord() {
        let word: [InputEvent] = [
            .move(200, 100), .left(true, 200, 100), .left(false, 200, 100), .left(true, 200, 100)
        ]
        for answers in [[(PointKind.text, 10.1)], [(.text, 10.8)], [(.unknown, 10.02), (.text, 10.4)]] {
            var lab = ContentTouchLab()
            lab.down(s)
            for (kind, time) in answers {
                if time > 10.5 {
                    lab.wait(until: 10.5)
                }
                lab.answer(kind, at: time)
            }
            lab.wait(until: 10.9)
            #expect(lab.takeEvents() == word)
            #expect(lab.newClicks == 1)
            #expect(lab.engine.hold == PictureHold(number: 2, point: s, selectsText: true))
            #expect(lab.engine.isDragging)
            #expect(lab.engine.blocksPinch)

            lab.move(CGPoint(x: 206, y: 100), at: 11)
            lab.up(CGPoint(x: 206, y: 100), at: 11.1)
            #expect(lab.takeEvents() == [
                .left(false, 200, 100), .move(200, 100), .right(true, 200, 100), .right(false, 200, 100)
            ])
            #expect(lab.last.question == nil)
        }
    }

    @Test("After a slide, the menu opens only when the text stays selected [control:content-menu-question]")
    func menuOpensOnTheSelection() {
        for (first, kind, number, time, opens) in [
            (nil, PointKind.selected, UInt32(3), 11.6, true),
            (PointKind.unknown, .selected, 3, 11.6, true),
            (nil, .selected, 3, 11.61, false),
            (.unknown, .selected, 3, 11.61, false),
            (nil, .text, 3, 11.3, false),
            (.text, .selected, 3, 11.3, false),
            (nil, .selected, 2, 11.3, false)
        ] {
            var lab = ContentTouchLab()
            lab.down(s)
            lab.answer(.text, at: 10.1)
            lab.wait(until: 10.5)
            _ = lab.takeEvents()
            lab.move(CGPoint(x: 260, y: 120), at: 11)
            #expect(lab.engine.hold == nil)
            lab.up(CGPoint(x: 260, y: 120), at: 11.1)
            #expect(lab.takeEvents() == [.move(260, 120), .left(false, 260, 120)])
            #expect(lab.last.question == KindQuestion(number: 3, point: CGPoint(x: 0.5, y: 100.0 / 225)))
            if let first {
                lab.answer(first, number: 3, at: 11.2)
                #expect(lab.takeEvents().isEmpty)
            }
            lab.answer(kind, number: number, at: time)
            #expect(lab.takeEvents() == (opens
                    ? [.move(200, 100), .right(true, 200, 100), .right(false, 200, 100)] : []))
            lab.answer(kind, number: number, at: time)
            #expect(lab.takeEvents().isEmpty)
        }
    }

    @Test("With no answer, a slide scrolls at 50 ms [control:content-no-answer]")
    func noAnswerScrollsAtTheLimit() {
        var lab = ContentTouchLab()
        lab.down(s)
        lab.move(CGPoint(x: 200, y: 120), at: 10.03)
        #expect(lab.engine.nextDeadline == 10.05)
        lab.wait(until: 10.049)
        #expect(lab.events.isEmpty)
        lab.wait(until: 10.05)
        #expect(lab.takeEvents() == [.move(200, 100), .scroll(0, 40, .began)])

        var slow = ContentTouchLab()
        slow.start.waitLimit = 0
        slow.down(s)
        slow.move(CGPoint(x: 200, y: 120), at: 10.001)
        #expect(slow.takeEvents() == [.move(200, 100), .scroll(0, 40, .began)])
    }

    @Test("A touch that stops a coast does not click, but it slides and holds [control:content-coast-stop]")
    func stoppedCoastDoesNotClick() {
        var lab = ContentTouchLab()
        lab.start.stopsCoast = true
        lab.down(s)
        lab.up(s, at: 10.1)
        #expect(lab.events.isEmpty)

        lab.down(s, at: 20)
        lab.answer(.page, at: 20.01)
        lab.move(CGPoint(x: 200, y: 120), at: 20.02)
        #expect(lab.takeEvents() == [.move(200, 100), .scroll(0, 40, .began)])
        lab.cancel()
        _ = lab.takeEvents()

        lab.down(s, at: 30)
        lab.up(s, at: 30.6)
        #expect(lab.takeEvents() == [.move(200, 100), .right(true, 200, 100), .right(false, 200, 100)])
    }

    @Test("A scroll bar that shows after a scroll does not catch the finger [control:content-bar-guard]")
    func scrollBarDoesNotCatchTheFinger() {
        for (stops, follows, kind, scrolls) in [
            (true, false, PointKind.movable, true), (false, true, .movable, true), (true, true, .handle, false)
        ] {
            var lab = ContentTouchLab()
            lab.start.stopsCoast = stops
            lab.start.followsScroll = follows
            lab.down(s)
            lab.answer(kind, at: 10.01)
            lab.move(CGPoint(x: 200, y: 120), at: 10.02)
            #expect(lab.events.contains(.scroll(0, 40, .began)) == scrolls)
            #expect(lab.events.contains(.left(true, 200, 100)) == !scrolls)
        }
    }
}
