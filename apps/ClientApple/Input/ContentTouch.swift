import CoreGraphics
import CoreProtocol
import Foundation

enum PictureTouchRules: Equatable, Sendable {
    case classic
    case content
}

struct KindQuestion: Equatable, Sendable {
    let number: UInt32
    let point: CGPoint
}

struct TouchStart: Equatable, Sendable {
    static let classic = Self(rules: .classic)

    var rules = PictureTouchRules.content
    var videoSize = CGSize.zero
    var number: UInt32 = 0
    var waitLimit: TimeInterval = 0
    var stopsCoast = false
    var followsScroll = false
    var steps = ScrollSteps.raw
}

struct PictureHold: Equatable, Sendable {
    let number: UInt32
    let point: CGPoint
    let selectsText: Bool
}

struct MenuQuestion: Equatable, Sendable {
    let number: UInt32
    let target: CGPoint
    let end: TimeInterval
}

struct ContentTouch: Equatable, Sendable {
    enum Stage: Equatable, Sendable {
        case landed
        case waiting(from: CGPoint)
        case scrolling(from: CGPoint)
        case held(at: CGPoint)
        case selecting(at: CGPoint, hasSlid: Bool)
    }

    let touchID: Int
    let startPoint: CGPoint
    let target: CGPoint
    let startTime: TimeInterval
    let viewport: DirectPictureTouchEngine.Viewport
    let start: TouchStart
    let isOnPicture: Bool
    var point: CGPoint
    var kind: PointKind?
    var stage = Stage.landed

    var movesTheThing: Bool? {
        kind.map { kind in
            switch kind {
            case .handle: true
            case .movable: !start.stopsCoast && !start.followsScroll
            case .unknown, .page, .text, .selected: false
            }
        }
    }

    var holdsButton: Bool {
        if case .selecting = stage { true } else { false }
    }

    var hasOpenScroll: Bool {
        if case .scrolling = stage { true } else { false }
    }

    var hold: PictureHold? {
        switch stage {
        case .landed, .waiting, .scrolling, .selecting(_, hasSlid: true): nil
        case .held: PictureHold(number: start.number, point: startPoint, selectsText: false)
        case .selecting(_, hasSlid: false): PictureHold(number: start.number, point: startPoint, selectsText: true)
        }
    }

    var deadline: TimeInterval? {
        switch stage {
        case .landed: isOnPicture ? startTime + DirectPictureTouchEngine.holdSeconds : nil
        case .waiting: startTime + start.waitLimit
        case .scrolling, .held, .selecting: nil
        }
    }

    var slideOrigin: CGPoint {
        let way = DirectPictureTouchEngine.distance(from: startPoint, to: point)
        guard way > 0 else {
            return startPoint
        }
        let share = min(1, DirectPictureTouchEngine.dragActivationDriftPoints / way)
        return CGPoint(
            x: startPoint.x + (point.x - startPoint.x) * share,
            y: startPoint.y + (point.y - startPoint.y) * share
        )
    }
}
