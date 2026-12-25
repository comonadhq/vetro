public extension DeviceInput {
    enum Step: Sendable {
        case press, lift, move
    }

    var step: Step {
        switch self {
        case let .simulatorFingers(fingers): fingers == nil ? .lift : .press
        }
    }
}
