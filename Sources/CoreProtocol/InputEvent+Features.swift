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
        case .key(_, _, _, names: .usLabel):
            features?.contains(.keyLabels) == true
        case .typedText:
            features?.contains(.textEntry) == true
        case let .device(input):
            features?.contains(input.feature) == true
        case .pointerMove, .scroll, .key, .dictatedText, .systemAction, .contentZoom:
            true
        }
    }
}

public extension InputEvent {
    func written(for features: ProtocolFeatureSet?) -> Self {
        guard case let .key(scancode, isDown, modifiers, .usLabel) = self, !isKnown(to: features) else {
            return self
        }
        return .key(scancode: scancode, isDown: isDown, modifiers: modifiers)
    }
}
