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
        guard isDown else {
            heldPositions.remove(scancode)
            return release(of: scancode, with: activeModifiers)
        }
        heldPositions.insert(scancode)
        return [.key(scancode: scancode, isDown: true, modifiers: activeModifiers)]
    }

    private mutating func pressLabelKey(_ label: UInt16, on layout: MacKeyLayout) -> [InjectedHIDAction] {
        let press = layout.press(ofLabel: label, with: activeModifiers)
        let held = press.isDeadKey ? Self.spaceScancode : press.scancode
        let lift = heldLabels[label] == held ? [] : liftLabelKey(label)
        heldLabels[label] = held
        guard press.isDeadKey else {
            return lift + [.key(scancode: held, isDown: true, modifiers: press.modifiers)]
        }
        return lift + [.key(scancode: press.scancode, isDown: true, modifiers: press.modifiers)]
            + release(of: press.scancode, with: press.modifiers)
            + [.key(scancode: held, isDown: true, modifiers: [])]
    }

    private mutating func liftLabelKey(_ label: UInt16) -> [InjectedHIDAction] {
        guard let held = heldLabels.removeValue(forKey: label) else {
            return []
        }
        return release(of: held, with: activeModifiers)
    }

    private func release(of scancode: UInt16, with modifiers: KeyModifiers) -> [InjectedHIDAction] {
        heldKeys.contains(scancode) ? [] : [.key(scancode: scancode, isDown: false, modifiers: modifiers)]
    }
}
