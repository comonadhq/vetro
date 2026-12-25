public extension DeviceInput {
    enum Step: Sendable {
        case press, lift, move
    }

    var step: Step {
        switch self {
        case let .simulatorFingers(fingers): fingers == nil ? .lift : .press
        case .pencil(.down): .press
        case .pencil(.up): .lift
        case .pencil(.hover), .pencil(.move), .pencil(.cancel), .pencil(.leave): .move
        }
    }
}
