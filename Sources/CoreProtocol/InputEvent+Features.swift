public extension MouseButton {
    func isKnown(to features: ProtocolFeatureSet?) -> Bool {
        switch self {
        case .left, .right, .middle:
            true
        case .back, .forward:
            features?.contains(.mouseSideButtons) == true
        }
    }
}

extension InputEvent {
    func isKnown(to features: ProtocolFeatureSet?) -> Bool {
        switch self {
        case let .pointerButton(button, _, _, _):
            button.isKnown(to: features)
        case .typedText:
            features?.contains(.textEntry) == true
        case let .device(input):
            features?.contains(input.feature) == true
        case .pointerMove, .scroll, .key, .dictatedText, .systemAction, .contentZoom:
            true
        }
    }
}
