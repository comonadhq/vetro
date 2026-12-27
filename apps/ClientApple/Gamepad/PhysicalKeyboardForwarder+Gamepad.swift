import CoreProtocol

extension PhysicalKeyboardForwarder {
    mutating func holdGameKeys(_ keys: Set<UInt16>) -> [InputEvent] {
        let wanted = isForwardingPaused ? [] : keys
        let lifted = Self.inPressOrder(gameKeys.subtracting(wanted)).reversed()
        let pressed = Self.inPressOrder(wanted.subtracting(gameKeys))
        return lifted.compactMap { setGameKey($0, isDown: false) } + pressed.compactMap { setGameKey($0, isDown: true) }
    }

    private mutating func setGameKey(_ key: UInt16, isDown: Bool) -> InputEvent? {
        let isHeldElsewhere = physicalHeldScancodes.contains(key) || heldOnScreenModifiers[key] != nil
        if isDown {
            gameKeys.insert(key)
        } else {
            gameKeys.remove(key)
        }
        return isHeldElsewhere ? nil : .key(scancode: key, isDown: isDown, modifiers: activeModifiers)
    }

    private static func inPressOrder(_ keys: Set<UInt16>) -> [UInt16] {
        keys.sorted { first, second in
            let areModifiers = (modifierBit(for: first) != nil, modifierBit(for: second) != nil)
            return areModifiers.0 == areModifiers.1 ? first < second : areModifiers.0
        }
    }
}
