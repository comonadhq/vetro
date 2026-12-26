import CoreGraphics

struct KeyboardPull: Equatable, Sendable {
    enum Goal: Equatable, Sendable {
        case show
        case hide
    }

    static let startPoints: CGFloat = 8
    static let keptShare: CGFloat = 0.28
    static let flickSpeed: CGFloat = 500

    let goal: Goal
    let keysHeight: CGFloat
    private(set) var travel: CGFloat = 0

    var shownShare: CGFloat {
        let way = max(1, keysHeight * (goal == .show ? 0.7 : 0.8))
        let share = min(max(travel / way, 0), 1)
        return goal == .show ? share : 1 - share
    }

    mutating func moved(by translation: CGSize) {
        travel = goal == .show ? -translation.height : translation.height
    }

    func reachesGoal(speed: CGSize) -> Bool {
        let share = goal == .show ? shownShare : 1 - shownShare
        let speedToGoal = goal == .show ? -speed.height : speed.height
        return share > Self.keptShare && speedToGoal > -Self.flickSpeed || share > 0 && speedToGoal > Self.flickSpeed
    }

    static func starts(with translation: CGSize) -> Bool {
        abs(translation.height) > abs(translation.width)
    }
}
