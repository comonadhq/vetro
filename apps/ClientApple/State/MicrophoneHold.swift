enum MicrophoneTouch: CaseIterable, Sendable {
    case tap
    case hold
    case lift
    case lost
}

struct MicrophoneHold: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case start
        case finish
        case giveUp
        case goOn
    }

    var isHeld = false

    mutating func take(_ touch: MicrophoneTouch, phase: AskDraft.Phase, isAsking: Bool) -> Step {
        switch (touch, phase) {
        case (.tap, .idle), (.hold, .idle):
            isHeld = touch == .hold
            return .start
        case (.tap, _), (.hold, _):
            return .finish
        case (.lift, .preparing) where isHeld, (.lost, .preparing) where isHeld:
            isHeld = false
            return isAsking ? .goOn : .giveUp
        case (.lift, .listening) where isHeld:
            return .finish
        case (.lost, .listening) where isHeld:
            isHeld = false
            return .finish
        case (.lift, _), (.lost, _):
            return .goOn
        }
    }
}
