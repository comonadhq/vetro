import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Drag Lock")
struct DragLockTests {
    struct Hand {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        var time = 0.0
        private let surface = PointerSurface(bounds: CGRect(x: 0, y: 0, width: 400, height: 400), pictureSize: CGSize(
            width: 400,
            height: 400
        ))

        mutating func down(_ id: Int, x: CGFloat = 100) -> TrackpadGestureOutput {
            engine.touchesBegan([sample(id, x)], at: time, cursor: &cursor)
        }

        mutating func slide(_ id: Int, to x: CGFloat) -> TrackpadGestureOutput {
            time += 0.1
            return engine.touchesMoved([sample(id, x)], at: time, surface: surface, cursor: &cursor)
        }

        mutating func lift(_ id: Int, x: CGFloat = 100, after seconds: TimeInterval = 0.1) -> TrackpadGestureOutput {
            time += seconds
            return engine.touchesEnded([sample(id, x)], at: time, cursor: &cursor)
        }

        mutating func tap(_ id: Int) -> TrackpadGestureOutput {
            let press = down(id)
            let end = lift(id)
            return TrackpadGestureOutput(events: press.events + end.events, haptic: end.haptic)
        }

        mutating func rest(_ seconds: TimeInterval) -> TrackpadGestureOutput {
            time += seconds
            return engine.evaluateHoldTimer(at: time, cursor: &cursor)
        }

        mutating func lock() {
            _ = down(1)
            _ = rest(0.33)
            _ = rest(0.38)
        }

        private func sample(_ id: Int, _ x: CGFloat) -> TrackpadTouchSample {
            TrackpadTouchSample(id: id, location: CGPoint(x: x, y: 100))
        }
    }

    @Test("A long hold locks, and the button goes down at the first move [control:drag-lock-starts]")
    func holdLocksAndTheMovePresses() {
        var hand = Hand()
        #expect(hand.down(1).events.isEmpty)
        #expect(hand.engine.nextHoldStageSeconds == 0.32)
        #expect(hand.rest(0.33).haptic == .dragCueArmed)
        #expect(abs((hand.engine.nextHoldStageSeconds ?? 0) - 0.38) < 0.0001)
        #expect(hand.rest(0.30) == .empty)
        #expect(hand.rest(0.08) == TrackpadGestureOutput(events: [], haptic: .dragLocked))
        #expect(hand.cursor.dragLock == .ready)
        #expect(!hand.cursor.isDragging)

        #expect(hand.slide(1, to: 108).events.isEmpty)
        let start = hand.cursor.normalizedPosition
        let events = hand.slide(1, to: 130).events
        #expect(events.count == 2)
        #expect(events.first == button(isDown: true, at: start))
        #expect(hand.cursor.dragLock == .locked)
        #expect(hand.cursor.isDragging)
    }

    @Test("Three strokes move one item with one press and no release [control:drag-lock-continues]")
    func strokesContinueTheDrag() {
        var hand = Hand()
        hand.lock()
        var events = hand.lift(1).events
        for id in 2 ... 4 {
            events += hand.down(id).events
            events += hand.slide(id, to: 160).events
            events += hand.slide(id, to: 200).events
            events += hand.lift(id, x: 200).events
        }
        #expect(buttons(events) == [true])
        #expect(events.count == 7)
        #expect(hand.cursor.isDragging)
        #expect(hand.cursor.normalizedPosition.x > 0.9)
    }

    @Test("One tap drops the item with no click, and the next tap clicks [control:drag-lock-drops]")
    func tapDropsTheItem() {
        var hand = Hand()
        hand.lock()
        _ = hand.slide(1, to: 160)
        _ = hand.lift(1, x: 160)
        let place = hand.cursor.normalizedPosition
        #expect(hand.tap(2) == TrackpadGestureOutput(events: [button(isDown: false, at: place)], haptic: .dragEnded))
        #expect(hand.cursor.dragLock == .none)
        #expect(!hand.cursor.isDragging)
        #expect(buttons(hand.tap(3).events) == [true, false])
    }

    @Test("A lock that nobody uses sends nothing [control:drag-lock-unused]")
    func unusedLockSendsNothing() {
        var hand = Hand()
        hand.lock()
        #expect(hand.lift(1).events.isEmpty)
        #expect(hand.cursor.dragLock == .ready)
        #expect(hand.tap(2).events.isEmpty)
        #expect(hand.cursor.dragLock == .none)
        #expect(buttons(hand.tap(3).events) == [true, false])
    }

    @Test("A second finger before the first move ends the lock and drags as before [control:drag-lock-second-finger]")
    func secondFingerBeforeTheMove() {
        var hand = Hand()
        hand.lock()
        _ = hand.down(2, x: 200)
        #expect(hand.cursor.dragLock == .none)
        #expect(buttons(hand.slide(2, to: 240).events) == [true])
        #expect(buttons(hand.lift(2, x: 240).events) == [false])
    }

    @Test("A second finger during the drag does nothing [control:drag-lock-second-finger-later]")
    func secondFingerDuringTheDrag() {
        var hand = Hand()
        hand.lock()
        _ = hand.slide(1, to: 160)
        #expect(hand.down(2, x: 300).events.isEmpty)
        #expect(hand.engine.blocksPinch)
        #expect(hand.slide(2, to: 360).events.isEmpty)
        #expect(hand.lift(2, x: 360).events.isEmpty)
        #expect(hand.cursor.dragLock == .locked)
        #expect(hand.slide(1, to: 180).events.count == 1)
    }

    @Test("Space takes over the button, and the item drops when Space goes up [control:drag-lock-space]")
    func spaceTakesOverTheButton() {
        var hand = Hand()
        hand.lock()
        _ = hand.slide(1, to: 160)
        #expect(hand.engine.isSpaceTheMouseButton)
        #expect(hand.engine.pressButton(cursor: &hand.cursor).events.isEmpty)
        #expect(hand.cursor.dragLock == .none)
        #expect(buttons(hand.engine.releaseButton(cursor: &hand.cursor).events) == [false])
        #expect(!hand.cursor.isDragging)
    }

    @Test("A cancelled touch ends the drag with one release [control:drag-lock-release]", arguments: [true, false])
    func cancelReleasesOneTime(hasMoved: Bool) {
        var hand = Hand()
        hand.lock()
        if hasMoved {
            _ = hand.slide(1, to: 160)
        }
        #expect(buttons(hand.engine.cancelActiveTouches(cursor: &hand.cursor).events) == (hasMoved ? [false] : []))
        #expect(hand.engine.cancelActiveTouches(cursor: &hand.cursor).events.isEmpty)
        #expect(hand.cursor.dragLock == .none)
    }

    @Test("A slow touch with no move does not drop the item")
    func restingFingerKeepsTheItem() {
        var hand = Hand()
        hand.lock()
        _ = hand.slide(1, to: 160)
        _ = hand.lift(1, x: 160)
        _ = hand.down(2)
        #expect(hand.rest(0.5) == .empty)
        #expect(hand.lift(2).events.isEmpty)
        #expect(hand.cursor.dragLock == .locked)
    }

    @Test("The label stays inside the picture and off the pointer [control:drag-lock-label-place]", arguments: [
        CGPoint(x: 0, y: 0), CGPoint(x: 400, y: 0), CGPoint(x: 200, y: 120), CGPoint(x: 0, y: 240),
        CGPoint(x: 400, y: 240), CGPoint(x: 360, y: 236)
    ])
    func labelStaysInside(pointer: CGPoint) {
        let size = CGSize(width: 400, height: 240)
        let buttons = CGRect(x: 336, y: 176, width: 52, height: 52)
        let center = DropLabelPlace.center(for: pointer, width: 120, in: size, clearOf: buttons)
        let label = CGRect(x: center.x - 60, y: center.y - 14, width: 120, height: 28)
        #expect(CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8).contains(label))
        #expect(!label.contains(pointer))
        #expect(!label.intersects(buttons))
    }

    private func button(isDown: Bool, at place: CGPoint) -> InputEvent {
        .pointerButton(button: .left, isDown: isDown, normalizedX: Float(place.x), normalizedY: Float(place.y))
    }

    private func buttons(_ events: [InputEvent]) -> [Bool] {
        events.compactMap { if case let .pointerButton(_, isDown, _, _) = $0 { isDown } else { nil } }
    }
}
