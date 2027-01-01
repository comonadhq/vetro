import CoreProtocol

extension HeldInputTracker {
    private static let spaceScancode: UInt16 = 0x31

    mutating func translateKey(
        _ scancode: UInt16,
        isDown: Bool,
        names: KeyName,
        on layout: MacKeyLayout
    ) -> [InjectedHIDAction] {
        switch (names, isDown) {
        case (.position, _): translatePositionKey(scancode, isDown: isDown)
        case (.usLabel, true): pressLabelKey(scancode, on: layout)
        case (.usLabel, false): liftLabelKey(scancode)
        }
    }

    private mutating func translatePositionKey(_ scancode: UInt16, isDown: Bool) -> [InjectedHIDAction] {
        if isDown {
            heldKeys.insert(scancode)
        } else {
            heldKeys.remove(scancode)
        }
        return [.key(scancode: scancode, isDown: isDown, modifiers: activeModifiers)]
    }

    private mutating func pressLabelKey(_ label: UInt16, on layout: MacKeyLayout) -> [InjectedHIDAction] {
        let press = layout.press(ofLabel: label, with: activeModifiers)
        let held = press.isDeadKey ? Self.spaceScancode : press.scancode
        let lift = heldLabels[label] == held ? [] : liftLabelKey(label)
        heldLabels[label] = held
        heldKeys.insert(held)
        guard press.isDeadKey else {
            return lift + [.key(scancode: held, isDown: true, modifiers: press.modifiers)]
        }
        return lift + [
            .key(scancode: press.scancode, isDown: true, modifiers: press.modifiers),
            .key(scancode: press.scancode, isDown: false, modifiers: press.modifiers),
            .key(scancode: held, isDown: true, modifiers: [])
        ]
    }

    private mutating func liftLabelKey(_ label: UInt16) -> [InjectedHIDAction] {
        guard let held = heldLabels.removeValue(forKey: label) else {
            return []
        }
        heldKeys.remove(held)
        return [.key(scancode: held, isDown: false, modifiers: activeModifiers)]
    }
}
