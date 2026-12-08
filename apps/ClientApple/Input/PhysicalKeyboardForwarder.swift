import CoreProtocol
import Foundation

enum KeyboardPauseReason: Equatable, Sendable {
    case workspaceBlurred
    case modalPresented
    case sceneInactive
    case sessionDisconnected
}

struct InputCheckCounters: Equatable, Sendable {
    var keysPressedCount = 0
    var keysReleasedCount = 0
    var syntheticReleasesCount = 0
    var pointerEventsCount = 0
    var scrollEventsCount = 0
    var systemActionsCount = 0
    var lastEventSummary = "None"
}

struct PhysicalKeyboardForwarder: Equatable, Sendable {
    private(set) var heldScancodes: Set<UInt16> = []
    private(set) var activeModifiers: KeyModifiers = []
    private(set) var onScreenModifiers: KeyModifiers = []
    private(set) var heldOnScreenModifiers: [UInt16: KeyModifiers] = [:]
    private(set) var isForwardingPaused = false
    private(set) var lastPauseReason: KeyboardPauseReason?
    private(set) var counters = InputCheckCounters()

    var activeHeldOnScreenModifiers: KeyModifiers {
        heldOnScreenModifiers.values.reduce(into: []) { $0.formUnion($1) }
    }

    var effectiveOnScreenModifiers: KeyModifiers {
        onScreenModifiers.union(activeHeldOnScreenModifiers)
    }

    mutating func handlePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) -> [InputEvent] {
        guard !isForwardingPaused,
              let scancode = MacKeycodeMap.macVirtualKey(forHIDUsage: hidUsageCode)
        else {
            return []
        }
        heldScancodes.insert(scancode)
        activeModifiers = modifiers
        let event = InputEvent.key(scancode: scancode, isDown: true, modifiers: modifiers)
        counters.keysPressedCount += 1
        counters.lastEventSummary = "Key down 0x\(String(scancode, radix: 16))"
        return [event]
    }

    mutating func handlePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) -> [InputEvent] {
        guard let scancode = MacKeycodeMap.macVirtualKey(forHIDUsage: hidUsageCode) else {
            return []
        }
        let wasHeld = heldScancodes.remove(scancode) != nil
        activeModifiers = modifiers
        guard wasHeld else {
            return []
        }
        let event = InputEvent.key(scancode: scancode, isDown: false, modifiers: modifiers)
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Key up 0x\(String(scancode, radix: 16))"
        return [event]
    }

    mutating func pauseAndReleaseAll(reason: KeyboardPauseReason) -> [InputEvent] {
        isForwardingPaused = true
        lastPauseReason = reason
        return releaseAllHeldKeysWithoutPausing()
    }

    mutating func releaseAllHeldKeysWithoutPausing() -> [InputEvent] {
        let sortedHeld = heldScancodes.sorted()
        var releasedEvents: [InputEvent] = []
        releasedEvents.reserveCapacity(sortedHeld.count)
        for scancode in sortedHeld {
            releasedEvents.append(.key(scancode: scancode, isDown: false, modifiers: []))
        }
        heldScancodes.removeAll()
        activeModifiers = []
        onScreenModifiers = []
        heldOnScreenModifiers.removeAll()
        if !releasedEvents.isEmpty {
            counters.syntheticReleasesCount += releasedEvents.count
            counters.lastEventSummary = "Synthetic release (\(releasedEvents.count) keys)"
        }
        return releasedEvents
    }

    mutating func resumeForwarding() {
        isForwardingPaused = false
        lastPauseReason = nil
    }

    mutating func toggleOnScreenModifier(_ modifier: KeyModifiers) {
        if onScreenModifiers.contains(modifier) {
            onScreenModifiers.remove(modifier)
        } else {
            onScreenModifiers.insert(modifier)
        }
    }

    mutating func limitOnScreenModifiers(to shown: KeyModifiers) {
        onScreenModifiers.formIntersection(shown)
    }

    mutating func beginHeldOnScreenModifier(_ modifier: ToolbarModifierKey) -> [InputEvent] {
        guard !isForwardingPaused, heldOnScreenModifiers[modifier.scancode] == nil else {
            return []
        }
        heldScancodes.insert(modifier.scancode)
        heldOnScreenModifiers[modifier.scancode] = modifier.keyModifier
        onScreenModifiers.remove(modifier.keyModifier)
        activeModifiers = activeModifiers.union(activeHeldOnScreenModifiers)
        counters.keysPressedCount += 1
        counters.lastEventSummary = "Hold modifier 0x\(String(modifier.scancode, radix: 16))"
        return [.key(scancode: modifier.scancode, isDown: true, modifiers: activeModifiers)]
    }

    mutating func endHeldOnScreenModifier(_ modifier: ToolbarModifierKey) -> [InputEvent] {
        guard heldOnScreenModifiers.removeValue(forKey: modifier.scancode) != nil else {
            return []
        }
        heldScancodes.remove(modifier.scancode)
        activeModifiers.remove(modifier.keyModifier)
        activeModifiers.formUnion(activeHeldOnScreenModifiers)
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Release modifier 0x\(String(modifier.scancode, radix: 16))"
        return [.key(scancode: modifier.scancode, isDown: false, modifiers: activeModifiers)]
    }

    mutating func tapOnScreenKey(scancode: UInt16, extraModifiers: KeyModifiers = []) -> [InputEvent] {
        let heldMods = activeHeldOnScreenModifiers
        let modifiers = heldMods.union(onScreenModifiers).union(extraModifiers)
        onScreenModifiers = []
        counters.keysPressedCount += 1
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Mac key 0x\(String(scancode, radix: 16))"
        return [
            .key(scancode: scancode, isDown: true, modifiers: modifiers),
            .key(scancode: scancode, isDown: false, modifiers: heldMods)
        ]
    }

    mutating func triggerShortcut(scancode: UInt16, modifiers: KeyModifiers) -> [InputEvent] {
        let heldMods = activeHeldOnScreenModifiers
        onScreenModifiers = []
        counters.keysPressedCount += 1
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Shortcut 0x\(String(scancode, radix: 16))"
        return [
            .key(scancode: scancode, isDown: true, modifiers: modifiers),
            .key(scancode: scancode, isDown: false, modifiers: heldMods)
        ]
    }

    mutating func recordEmittedEvents(_ events: [InputEvent]) {
        for event in events {
            switch event {
            case .pointerMove, .pointerButton:
                counters.pointerEventsCount += 1
                counters.lastEventSummary = Self.describeEvent(event)
            case .scroll:
                counters.scrollEventsCount += 1
                counters.lastEventSummary = Self.describeEvent(event)
            case .systemAction, .contentZoom:
                counters.systemActionsCount += 1
                counters.lastEventSummary = Self.describeEvent(event)
            case .key, .dictatedText:
                break
            }
        }
    }

    private static func describeEvent(_ event: InputEvent) -> String {
        switch event {
        case let .pointerMove(x, y):
            String(format: "Move (%.2f, %.2f)", x, y)
        case let .pointerButton(button, isDown, _, _):
            "\(button) \(isDown ? "down" : "up")"
        case let .scroll(dx, dy, _, _):
            String(format: "Scroll (%.1f, %.1f)", dx, dy)
        case let .key(scancode, isDown, _):
            "Key \(isDown ? "down" : "up") 0x\(String(scancode, radix: 16))"
        case .dictatedText:
            "Dictated text"
        case let .systemAction(action):
            "Action \(action)"
        case let .contentZoom(phase, delta):
            String(format: "Zoom %@ (%.2f)", String(describing: phase), delta)
        }
    }
}
