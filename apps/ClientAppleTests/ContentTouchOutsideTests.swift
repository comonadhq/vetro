import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("A touch beside the Mac picture")
struct ContentTouchOutsideTests {
    struct Side: Sendable {
        let size: CGSize
        let outside: CGPoint
        let inside: CGPoint
        let slide: CGPoint
        let edge: CGPoint
    }

    static let sides = [
        Side(
            size: CGSize(width: 400, height: 825),
            outside: CGPoint(x: 200, y: 299),
            inside: CGPoint(x: 200, y: 301),
            slide: CGPoint(x: 200, y: 400),
            edge: CGPoint(x: 0.5, y: 0)
        ),
        Side(
            size: CGSize(width: 400, height: 825),
            outside: CGPoint(x: 200, y: 526),
            inside: CGPoint(x: 200, y: 524),
            slide: CGPoint(x: 200, y: 400),
            edge: CGPoint(x: 0.5, y: 1)
        ),
        Side(
            size: CGSize(width: 1000, height: 225),
            outside: CGPoint(x: 299, y: 112.5),
            inside: CGPoint(x: 301, y: 112.5),
            slide: CGPoint(x: 400, y: 112.5),
            edge: CGPoint(x: 0, y: 0.5)
        ),
        Side(
            size: CGSize(width: 1000, height: 225),
            outside: CGPoint(x: 701, y: 112.5),
            inside: CGPoint(x: 699, y: 112.5),
            slide: CGPoint(x: 600, y: 112.5),
            edge: CGPoint(x: 1, y: 0.5)
        )
    ]

    @Test(
        "A hold or a slide from beside the picture shows no ring and sends nothing [control:content-outside]",
        arguments: sides,
        [CGFloat(1), 3]
    )
    func holdBesideThePictureDoesNothing(side: Side, zoom: CGFloat) {
        var start = ContentTouchLab(size: side.size)
        start.cursor.setZoomScale(zoom)

        var held = start
        held.down(side.outside)
        #expect(held.last.question == nil)
        #expect(held.engine.nextDeadline == nil)
        held.wait(until: 10.5)
        #expect(held.engine.hold == nil)
        held.up(side.outside, at: 10.5)
        #expect(held.events.isEmpty)
        #expect(held.engine.mode == .idle)

        var slid = start
        slid.down(side.outside)
        slid.answer(.movable, at: 10.01)
        slid.move(side.slide, at: 10.02)
        slid.wait(until: 10.6)
        slid.up(side.slide, at: 10.7)
        #expect(slid.events.isEmpty)
        #expect(slid.engine.mode == .idle)

        var inside = start
        inside.down(side.inside)
        #expect(inside.last.question?.number == 2)
        inside.wait(until: 10.5)
        #expect(inside.engine.hold == PictureHold(number: 2, point: side.inside, selectsText: false))
    }

    @Test("A tap beside the picture still clicks at its edge [control:content-outside-tap]", arguments: sides)
    func tapBesideThePictureClicksAtTheEdge(side: Side) {
        var lab = ContentTouchLab(size: side.size)
        lab.down(side.outside)
        lab.up(side.outside, at: 10.499)
        let (x, y) = (Float(side.edge.x), Float(side.edge.y))
        #expect(lab.events == [
            .pointerMove(normalizedX: x, normalizedY: y),
            .pointerButton(button: .left, isDown: true, normalizedX: x, normalizedY: y),
            .pointerButton(button: .left, isDown: false, normalizedX: x, normalizedY: y)
        ])
    }

    @Test("A second thumb ends the hold of the first one, with no menu and no drag [control:content-two-thumbs]")
    func secondThumbEndsTheHold() {
        for (landsAt, liftsAt) in [(10.4, 10.45), (10.4, 11.5), (10.6, 10.65), (10.6, 11.5)] {
            var lab = ContentTouchLab()
            lab.down(CGPoint(x: 60, y: 150))
            lab.answer(.movable, at: 10.02)
            lab.wait(until: 10.4)
            lab.down(CGPoint(x: 340, y: 150), id: 2, at: landsAt)
            #expect(lab.engine.hold == nil)
            #expect(lab.engine.nextDeadline == nil)
            #expect(lab.engine.hasTwoStillFingers)
            lab.wait(until: liftsAt)
            lab.up(CGPoint(x: 340, y: 150), id: 2, at: liftsAt)
            lab.up(CGPoint(x: 60, y: 150), at: liftsAt + 0.01)
            #expect(lab.events.isEmpty, "\(landsAt) \(liftsAt)")
            #expect(lab.engine.mode == .idle)
        }
    }

    @Test("A second thumb lets go of a selected word and opens no menu [control:content-thumb-on-text]")
    func secondThumbLetsGoOfTheWord() {
        let word: [InputEvent] = [
            .move(60, 150), .left(true, 60, 150), .left(false, 60, 150), .left(true, 60, 150), .left(false, 60, 150)
        ]
        for timerComesFirst in [true, false] {
            for liftsFirstThumbFirst in [true, false] {
                var lab = ContentTouchLab()
                lab.down(CGPoint(x: 60, y: 150))
                lab.answer(.text, at: 10.02)
                if timerComesFirst {
                    lab.wait(until: 10.5)
                }
                lab.down(CGPoint(x: 340, y: 150), id: 2, at: 10.6)
                #expect(lab.engine.hold == nil)
                #expect(!lab.engine.isDragging)
                #expect(!lab.cursor.isDragging)
                #expect(lab.events == word)
                let lifts = [(CGPoint(x: 60, y: 150), 1), (CGPoint(x: 340, y: 150), 2)]
                for (point, id) in liftsFirstThumbFirst ? lifts : lifts.reversed() {
                    lab.up(point, id: id, at: 10.65)
                }
                #expect(lab.events == word)
                #expect(lab.engine.mode == .idle)
            }
        }
    }
}
