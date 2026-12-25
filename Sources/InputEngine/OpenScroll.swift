import CoreProtocol

struct OpenScroll: Equatable, Sendable {
    private enum Stage: Equatable {
        case closed
        case active
        case momentum
        case refused
    }

    private var stage = Stage.closed

    var isOpen: Bool {
        stage == .active || stage == .momentum
    }

    mutating func accepts(_ phase: ScrollGesturePhase) -> Bool {
        switch (stage, phase) {
        case (.refused, .none):
            return true
        case (_, .active(.began)):
            stage = .active
        case (.refused, _):
            return false
        case (_, .momentum(.began)):
            stage = .momentum
        case (.active, .active(.ended)), (.active, .active(.cancelled)), (.momentum, .momentum(.ended)):
            stage = .closed
        case (_, .none), (_, .active), (_, .momentum):
            break
        }
        return true
    }

    mutating func close() -> ScrollGesturePhase? {
        switch stage {
        case .closed, .refused:
            return nil
        case .active:
            stage = .refused
            return .active(.cancelled)
        case .momentum:
            stage = .refused
            return .momentum(.ended)
        }
    }
}
