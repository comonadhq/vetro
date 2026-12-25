import CoreGraphics
import Foundation
import Testing
@testable import VetroClient

@Suite("Two Thumbs at Rest")
struct ThumbRestEngineTests {
    typealias Step = ThumbRestEngine.Step

    private static let phone: CGFloat = 874
    private static let pad: CGFloat = 1210

    private struct Hand {
        var engine = ThumbRestEngine()
        var steps: [Step] = []
        let width: CGFloat
        var canRest = true

        mutating func down(_ id: Int, _ x: CGFloat, _ time: TimeInterval, on routing: FingerRouting = .movesPointer) {
            let thumb = ThumbRestEngine.Thumb(id: id, at: CGPoint(x: x, y: 280), routing: routing, landedAt: time)
            steps += [engine.began(thumb, width: width, canRest: canRest)].compactMap(\.self)
        }

        mutating func move(_ id: Int, _ x: CGFloat, y: CGFloat = 280) {
            steps += [engine.moved(id: id, to: CGPoint(x: x, y: y))].compactMap(\.self)
        }

        mutating func up(_ id: Int) {
            steps += [engine.ended(id: id)].compactMap(\.self)
        }

        mutating func wait(until time: TimeInterval) {
            steps += [engine.timePassed(to: time, canRest: canRest)].compactMap(\.self)
        }
    }

    struct Landing: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var width = phone
        var left: CGFloat = 112
        var right: CGFloat = 762
        var gap: TimeInterval = 0.05
    }

    @Test("Two still thumbs count at the rest place of each device [control:thumb-rest-counts]", arguments: [
        Landing(testDescription: "iPhone"),
        Landing(testDescription: "iPhone, near the edges", left: 21, right: 853),
        Landing(testDescription: "iPhone, near the middle", left: 367),
        Landing(testDescription: "small iPhone", width: 667, right: 555),
        Landing(testDescription: "iPad", width: pad, left: 265, right: 945),
        Landing(testDescription: "iPad, near the edges", width: pad, left: 21, right: 1189)
    ])
    func twoStillThumbsCount(landing: Landing) {
        let (width, left, right) = (landing.width, landing.left, landing.right)
        for (first, second) in [(left, right), (right, left)] {
            var hand = Hand(width: width)
            hand.down(1, first, 0)
            hand.down(2, second, 0.30)
            #expect(hand.steps == [.start])
            hand.move(1, first + 10)
            hand.wait(until: 0.59)
            #expect(hand.steps == [.start])
            hand.wait(until: 0.60)
            #expect(hand.steps == [.start, .rest])
            hand.up(1)
            hand.up(2)
            hand.wait(until: 2)
            #expect(hand.steps == [.start, .rest])
            #expect(hand.engine.phase == .idle)
        }
    }

    @Test("Other touches of two fingers never count [control:thumb-rest-other-touches]", arguments: [
        Landing(testDescription: "a hand that holds the device", left: 19),
        Landing(testDescription: "a hand at the other edge", right: 855),
        Landing(testDescription: "two fingers of one hand", left: 380, right: 560),
        Landing(testDescription: "both thumbs on the left", right: 340),
        Landing(testDescription: "a left thumb too near to the middle", left: 368),
        Landing(testDescription: "a right thumb too near to the middle", left: 21, right: 506),
        Landing(testDescription: "two thumbs near each other", left: 300, right: 692),
        Landing(testDescription: "a late second thumb", gap: 0.31)
    ])
    func otherTouchesNeverCount(landing: Landing) {
        var hand = Hand(width: landing.width)
        hand.down(1, landing.left, 0)
        hand.down(2, landing.right, landing.gap)
        hand.wait(until: 3)
        hand.up(1)
        hand.up(2)
        #expect(hand.steps.isEmpty)
    }

    enum Ending: CaseIterable {
        case lift
        case scroll
        case pinch
        case thirdFinger
        case notAllowed
    }

    @Test(
        "A tap, a scroll, a pinch and a third finger stop the rest [control:thumb-rest-stops]",
        arguments: Ending.allCases
    )
    func otherGesturesStopTheRest(ending: Ending) {
        var hand = Hand(width: Self.phone)
        hand.down(1, 112, 0)
        hand.down(2, 762, 0.05)
        switch ending {
        case .lift: hand.up(1)
        case .scroll: hand.move(1, 112, y: 269)
        case .pinch: hand.move(2, 751)
        case .thirdFinger: hand.down(3, 500, 0.1)
        case .notAllowed: hand.canRest = false
        }
        hand.wait(until: 0.36)
        hand.canRest = true
        hand.wait(until: 3)
        #expect(hand.steps == [.start, .stop])
    }

    @Test("A thumb on the picture in Touch and one on the trackpad make no pair [control:thumb-rest-two-surfaces]")
    func twoSurfacesMakeNoPair() {
        var hand = Hand(width: Self.phone)
        hand.down(1, 112, 0, on: .touchesPicture)
        hand.down(2, 762, 0.05)
        hand.wait(until: 3)
        #expect(hand.steps.isEmpty)
    }

    @Test("A thumb that lands while the hand is busy makes no pair [control:thumb-rest-busy-landing]")
    func busyLandingMakesNoPair() {
        var hand = Hand(width: Self.phone, canRest: false)
        hand.down(1, 112, 0)
        hand.canRest = true
        hand.down(2, 762, 0.05)
        hand.wait(until: 3)
        #expect(hand.steps.isEmpty)
    }

    @Test("A thumb that moves first never makes a pair [control:thumb-rest-moving-thumb]")
    func movingThumbMakesNoPair() {
        var hand = Hand(width: Self.phone)
        hand.down(1, 112, 0)
        hand.move(1, 123)
        hand.down(2, 762, 0.1)
        hand.wait(until: 3)
        #expect(hand.steps.isEmpty)
    }

    @Test("After the rest, a move of 18 points takes the change back one time [control:thumb-rest-take-back]")
    func moveTakesTheChangeBack() {
        var hand = Hand(width: Self.phone)
        hand.down(1, 112, 0)
        hand.down(2, 762, 0.05)
        hand.move(1, 118)
        hand.wait(until: 0.35)
        hand.move(1, 135)
        #expect(hand.steps == [.start, .rest])
        hand.move(1, 136)
        #expect(hand.steps == [.start, .rest, .takeBack])
        hand.move(2, 700)
        hand.up(1)
        hand.up(2)
        #expect(hand.steps == [.start, .rest, .takeBack])
    }

    @Test("Another gesture stops a rest, or it takes the change back [control:thumb-rest-other-gesture]")
    func otherGestureEndsTheRest() {
        for (time, step) in [(0.2, Step.stop), (0.4, .takeBack)] {
            var hand = Hand(width: Self.phone)
            hand.down(1, 112, 0)
            #expect(hand.engine.otherGestureStarts() == nil)
            hand.down(2, 762, 0.05)
            hand.wait(until: time)
            #expect(hand.engine.otherGestureStarts() == step)
            #expect(hand.engine.otherGestureStarts() == nil)
            hand.wait(until: 3)
            #expect(hand.engine.phase == .over)
        }
    }

    @Test("Each finger must lift before the next rest [control:thumb-rest-next]")
    func nextRestNeedsFreeHands() {
        var hand = Hand(width: Self.phone)
        hand.down(1, 112, 0)
        hand.down(2, 762, 0.05)
        hand.wait(until: 0.35)
        hand.up(1)
        hand.down(3, 112, 0.5)
        hand.down(4, 760, 0.55)
        hand.wait(until: 1)
        #expect(hand.steps == [.start, .rest])
        for finger in 2 ... 4 {
            hand.up(finger)
        }
        hand.down(5, 112, 2)
        hand.down(6, 762, 2)
        hand.wait(until: 2.31)
        #expect(hand.steps == [.start, .rest, .start, .rest])
    }
}
