import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("More fingers, one release and old answers")
struct ContentTouchFingerTests {
    private let s = CGPoint(x: 200, y: 100)
    private let second = CGPoint(x: 240, y: 100)

    enum Moment: CaseIterable, Sendable {
        case landed, waiting, held, scrolling, selecting, dragging
    }

    @Test("A second finger keeps the rules of today before a start [control:content-fingers]")
    func secondFingerBeforeAStart() {
        for (moment, opensMenu) in [(Moment.landed, true), (.waiting, false), (.held, false)] {
            var lab = lab(at: moment)
            _ = lab.takeEvents()
            let time = lab.time
            lab.down(second, id: 2, at: time)
            #expect(lab.engine.hold == nil)
            #expect(!lab.engine.blocksPinch)
            var pan = lab
            lab.up(second, id: 2, at: time + 0.05)
            lab.up(lab.place, at: time + 0.06)
            #expect(
                lab.events.contains { if case .pointerButton(.right, true, _, _) = $0 { true } else { false } }
                    == opensMenu,
                "\(moment)"
            )
            #expect(lab.engine.mode == .idle)

            pan.move(CGPoint(x: pan.place.x, y: pan.place.y + 20), at: time + 0.02)
            pan.move(CGPoint(x: second.x, y: second.y + 20), id: 2, at: time + 0.02)
            #expect(pan.takeEvents().last == .scroll(0, 40, .began))
            pan.move(CGPoint(x: second.x, y: second.y + 30), id: 2, at: time + 0.03)
            #expect(pan.takeEvents() == [.scroll(0, 20, .changed)])
        }
    }

    @Test("A second finger changes no scroll, no selection and no move [control:content-second-finger]", arguments: [
        Moment.scrolling, .selecting, .dragging
    ])
    func secondFingerChangesNothing(moment: Moment) {
        var lab = lab(at: moment)
        _ = lab.takeEvents()
        lab.down(second, id: 2, at: lab.time + 0.3)
        lab.move(CGPoint(x: 240, y: 140), id: 2, at: lab.time + 0.31)
        #expect(lab.events.allSatisfy { if case .pointerMove = $0 { true } else { false } })
        #expect(lab.engine.blocksPinch == (moment != .scrolling))
        _ = lab.takeEvents()
        lab.up(CGPoint(x: 240, y: 140), id: 2, at: lab.time + 0.32)
        #expect(lab.takeEvents().isEmpty)
        lab.move(CGPoint(x: 200, y: 160), at: lab.time + 0.33)
        #expect(lab.takeEvents() == [moment == .scrolling ? .scroll(0, 160, .changed) : .move(200, 160)])

        lab.down(second, id: 2, at: lab.time + 0.34)
        lab.up(CGPoint(x: 200, y: 160), at: lab.time + 0.35)
        #expect(lab.engine.mode == .suppressed)
        _ = lab.takeEvents()
        lab.move(CGPoint(x: 240, y: 200), id: 2, at: lab.time + 0.36)
        lab.up(CGPoint(x: 240, y: 200), id: 2, at: lab.time + 0.37)
        #expect(lab.takeEvents().isEmpty)
        #expect(lab.engine.mode == .idle)
    }

    @Test("A third finger ends a scroll and starts a swipe [control:content-third-finger]")
    func thirdFingerStartsASwipe() {
        var lab = lab(at: .scrolling)
        _ = lab.takeEvents()
        lab.down(second, id: 2, at: lab.time + 0.01)
        lab.down(CGPoint(x: 280, y: 100), id: 3, at: lab.time + 0.02)
        #expect(lab.takeEvents() == [.scroll(0, 0, .cancelled)])
        #expect(lab.engine.blocksPinch)
    }

    @Test(
        "Each end lifts one time, and a second end lifts nothing [control:content-lift-once]",
        arguments: Moment.allCases
    )
    func cancelLiftsOneTime(moment: Moment) {
        var lab = lab(at: moment)
        let place = lab.cursor.normalizedPosition
        _ = lab.takeEvents()
        lab.cancel()
        let ends = lab.takeEvents()
        switch moment {
        case .landed, .waiting, .held:
            #expect(ends.isEmpty)
        case .scrolling:
            #expect(ends == [.scroll(0, 0, .cancelled)])
        case .selecting, .dragging:
            #expect(ends == [.pointerButton(
                button: .left, isDown: false, normalizedX: Float(place.x), normalizedY: Float(place.y)
            )])
        }
        #expect(lab.engine.mode == .idle)
        #expect(!lab.cursor.isDragging)
        #expect(lab.engine.nextDeadline == nil)
        lab.cancel()
        lab.wait(until: 100)
        #expect(lab.takeEvents().isEmpty)
    }

    @Test("An answer for another touch changes nothing [control:content-old-answer]", arguments: Moment.allCases)
    func oldAnswerChangesNothing(moment: Moment) {
        for number in [UInt32(1), 3, 4] {
            var lab = lab(at: moment)
            let engine = lab.engine
            _ = lab.takeEvents()
            lab.answer(.handle, number: number, at: lab.time)
            #expect(lab.engine == engine)
            #expect(lab.events.isEmpty)
        }
        var lab = ContentTouchLab()
        lab.down(s)
        lab.answer(.page, at: 10.01)
        lab.answer(.handle, at: 10.02)
        lab.move(CGPoint(x: 200, y: 120), at: 10.03)
        #expect(lab.events == [.move(200, 100), .scroll(0, 40, .began)])
    }

    @Test("A held left button of another source stops each press [control:content-one-left-owner]")
    func anotherSourceKeepsItsButton() {
        for moment in [Moment.landed, .held] {
            for kind in [PointKind.movable, .text] {
                var lab = lab(at: moment)
                lab.isLeftFree = false
                lab.answer(kind, at: lab.time)
                lab.wait(until: 10.5)
                lab.move(CGPoint(x: 230, y: 100), at: 10.6)
                lab.up(CGPoint(x: 230, y: 100), at: 10.7)
                #expect(lab.events.isEmpty, "\(moment) \(kind)")
                #expect(lab.engine.mode == .idle)
            }
        }
        var tap = ContentTouchLab()
        tap.isLeftFree = false
        tap.down(s)
        tap.up(s, at: 10.1)
        #expect(tap.events.isEmpty)

        var late = ContentTouchLab()
        late.isLeftFree = false
        late.down(s)
        late.answer(.text, at: 10.1)
        late.down(CGPoint(x: 260, y: 100), id: 2, at: 10.6)
        #expect(late.events.isEmpty)
    }

    @Test("A new touch or an end forgets the menu [control:content-menu-forgotten]")
    func newTouchForgetsTheMenu() {
        for startsATouch in [true, false] {
            var lab = ContentTouchLab()
            lab.down(s)
            lab.answer(.text, at: 10.1)
            lab.wait(until: 10.5)
            lab.move(CGPoint(x: 260, y: 120), at: 11)
            lab.up(CGPoint(x: 260, y: 120), at: 11.1)
            if startsATouch {
                lab.start.number = 4
                lab.down(CGPoint(x: 20, y: 20), at: 11.2)
            } else {
                lab.cancel()
            }
            _ = lab.takeEvents()
            lab.answer(.selected, number: 3, at: 11.3)
            #expect(lab.takeEvents().isEmpty)
        }
    }

    @Test("A second tap hits the point of the first one [control:content-second-tap]")
    func secondTapHitsTheFirstPoint() {
        var lab = ContentTouchLab()
        lab.down(s)
        lab.up(s, at: 10.1)
        lab.down(CGPoint(x: 215, y: 110), at: 10.4)
        lab.up(CGPoint(x: 215, y: 110), at: 10.45)
        let tap: [InputEvent] = [.move(200, 100), .left(true, 200, 100), .left(false, 200, 100)]
        #expect(lab.events == tap + tap)
    }

    private func lab(at moment: Moment) -> ContentTouchLab {
        var lab = ContentTouchLab()
        lab.down(s)
        switch moment {
        case .landed: break
        case .waiting: lab.move(CGPoint(x: 200, y: 120), at: 10.02)
        case .held: lab.wait(until: 10.5)
        case .scrolling:
            lab.answer(.page, at: 10.01)
            lab.move(CGPoint(x: 200, y: 120), at: 10.02)
        case .selecting:
            lab.answer(.text, at: 10.01)
            lab.wait(until: 10.5)
            lab.move(CGPoint(x: 200, y: 120), at: 10.51)
        case .dragging:
            lab.answer(.movable, at: 10.01)
            lab.move(CGPoint(x: 200, y: 120), at: 10.02)
        }
        return lab
    }
}

private extension ContentTouchLab {
    var place: CGPoint {
        engine.activeTouches[1] ?? CGPoint(x: 200, y: 100)
    }

    var time: TimeInterval {
        switch engine.mode {
        case let .content(touch) where touch.holdsButton || engine.hold != nil: 10.6
        default: 10.03
        }
    }
}
