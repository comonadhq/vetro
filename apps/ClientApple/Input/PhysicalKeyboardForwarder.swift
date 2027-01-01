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
    var lastEventSummary: LocalizedStringResource = "None"
}

enum OutboundPhysicalKeyDown: Equatable, Sendable {
    case initial(token: UInt64)
    case repeatPress(token: UInt64)
}

enum ModifierHolder: Hashable, Sendable {
    case finger
    case pointer(MouseButton)
    case pencil
}

struct PhysicalKeyboardForwarder: Equatable, Sendable {
    private(set) var physicalHeldScancodes: Set<UInt16> = []
    private(set) var physicalModifiers: KeyModifiers = []
    private(set) var onScreenModifiers: KeyModifiers = []
    private(set) var heldOnScreenModifiers: [UInt16: KeyModifiers] = [:]
    var gameKeys: Set<UInt16> = []
    private var modifierHolders: [ToolbarModifierKey: Set<ModifierHolder>] = [:]
    private var tapModifiers: [UInt16: KeyModifiers] = [:]
    private var modifiersAtPress: [UInt16: KeyModifiers] = [:]
    private(set) var pointerButtonDownCount = 0
    private(set) var isForwardingPaused = false
    private(set) var lastPauseReason: KeyboardPauseReason?
    private(set) var counters = InputCheckCounters()
    private(set) var lastPhysicalKeyDown: OutboundPhysicalKeyDown?
    private var nextPhysicalKeyDownToken: UInt64 = 0
    private var physicalKeyDownTokens: [UInt16: UInt64] = [:]

    var lastPhysicalKeyDownToken: UInt64? {
        switch lastPhysicalKeyDown {
        case let .initial(token), let .repeatPress(token):
            token
        case nil:
            nil
        }
    }

    var heldScancodes: Set<UInt16> {
        physicalHeldScancodes.union(heldOnScreenModifiers.keys).union(gameKeys)
    }

    var activeHeldOnScreenModifiers: KeyModifiers {
        heldOnScreenModifiers.values.reduce(into: []) { $0.formUnion($1) }
    }

    var activeModifiers: KeyModifiers {
        gameKeys.compactMap(Self.modifierBit).reduce(physicalModifiers.union(activeHeldOnScreenModifiers)) {
            $0.union($1)
        }
    }

    var effectiveOnScreenModifiers: KeyModifiers {
        onScreenModifiers.union(activeHeldOnScreenModifiers)
    }

    mutating func handlePhysicalKeyDown(hidUsageCode: UInt16, modifiers: KeyModifiers) -> [InputEvent] {
        guard !isForwardingPaused,
              let scancode = MacKeycodeMap.macVirtualKey(forHIDUsage: hidUsageCode)
        else {
            lastPhysicalKeyDown = nil
            return []
        }
        let alreadyHeldPhysically = physicalHeldScancodes.contains(scancode)
        let alreadyHeldOnScreen = heldOnScreenModifiers[scancode] != nil || gameKeys.contains(scancode)
        let token: UInt64
        if alreadyHeldPhysically, let existingToken = physicalKeyDownTokens[scancode] {
            token = existingToken
        } else {
            nextPhysicalKeyDownToken &+= 1
            token = nextPhysicalKeyDownToken
            physicalKeyDownTokens[scancode] = token
        }
        if alreadyHeldOnScreen {
            lastPhysicalKeyDown = nil
        } else {
            lastPhysicalKeyDown = alreadyHeldPhysically ? .repeatPress(token: token) : .initial(token: token)
        }
        physicalHeldScancodes.insert(scancode)
        physicalModifiers = modifiers
        guard !alreadyHeldOnScreen else {
            return []
        }
        let combined = activeModifiers
        let event = InputEvent.key(scancode: scancode, isDown: true, modifiers: combined)
        counters.keysPressedCount += 1
        counters.lastEventSummary = "Key down 0x\(String(scancode, radix: 16))"
        return [event]
    }

    mutating func handlePhysicalKeyUp(hidUsageCode: UInt16, modifiers: KeyModifiers) -> [InputEvent] {
        guard let scancode = MacKeycodeMap.macVirtualKey(forHIDUsage: hidUsageCode) else {
            return []
        }
        physicalKeyDownTokens.removeValue(forKey: scancode)
        let wasHeld = physicalHeldScancodes.remove(scancode) != nil
        physicalModifiers = modifiers
        guard wasHeld, heldOnScreenModifiers[scancode] == nil, !gameKeys.contains(scancode) else {
            return []
        }
        let combined = activeModifiers
        let event = InputEvent.key(scancode: scancode, isDown: false, modifiers: combined)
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
        physicalHeldScancodes.removeAll()
        physicalKeyDownTokens.removeAll()
        lastPhysicalKeyDown = nil
        physicalModifiers = []
        onScreenModifiers = []
        heldOnScreenModifiers.removeAll()
        gameKeys.removeAll()
        modifierHolders.removeAll()
        if !releasedEvents.isEmpty {
            counters.syntheticReleasesCount += releasedEvents.count
            counters.lastEventSummary = "Keys that Vetro released: \(releasedEvents.count)"
        }
        return releasedEvents
    }

    func hasActivePhysicalKeyDown(_ scancode: UInt16, token: UInt64) -> Bool {
        physicalKeyDownTokens[scancode] == token
    }

    mutating func clearUnsentPhysicalKeyDown(_ scancode: UInt16, token: UInt64) {
        guard physicalKeyDownTokens[scancode] == token else {
            return
        }
        physicalKeyDownTokens.removeValue(forKey: scancode)
        physicalHeldScancodes.remove(scancode)
        if let modifier = Self.modifierBit(for: scancode),
           !physicalHeldScancodes.contains(where: { Self.modifierBit(for: $0) == modifier }) {
            physicalModifiers.remove(modifier)
        }
        if physicalHeldScancodes.isEmpty {
            physicalModifiers = []
        }
    }

    static func modifierBit(for scancode: UInt16) -> KeyModifiers? {
        switch scancode {
        case MacKeycodeMap.shift, 0x3C: .shift
        case MacKeycodeMap.control, 0x3E: .control
        case MacKeycodeMap.option, 0x3D: .option
        case MacKeycodeMap.command, 0x36: .command
        default: nil
        }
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

    mutating func clearTappedModifiers() {
        onScreenModifiers = []
    }

    mutating func beginHeldOnScreenModifier(
        _ modifier: ToolbarModifierKey,
        by holder: ModifierHolder = .finger
    ) -> [InputEvent] {
        guard !isForwardingPaused else {
            return []
        }
        onScreenModifiers.remove(modifier.keyModifier)
        modifierHolders[modifier, default: []].insert(holder)
        guard heldOnScreenModifiers[modifier.scancode] == nil else {
            return []
        }
        let alreadyHeldPhysically = physicalHeldScancodes.contains(modifier.scancode)
            || gameKeys.contains(modifier.scancode)
        heldOnScreenModifiers[modifier.scancode] = modifier.keyModifier
        guard !alreadyHeldPhysically else {
            return []
        }
        counters.keysPressedCount += 1
        counters.lastEventSummary = "Hold modifier 0x\(String(modifier.scancode, radix: 16))"
        return [.key(scancode: modifier.scancode, isDown: true, modifiers: activeModifiers)]
    }

    mutating func endHeldOnScreenModifier(
        _ modifier: ToolbarModifierKey,
        by holder: ModifierHolder = .finger
    ) -> [InputEvent] {
        modifierHolders[modifier]?.remove(holder)
        guard modifierHolders[modifier]?.isEmpty != false,
              heldOnScreenModifiers.removeValue(forKey: modifier.scancode) != nil,
              !physicalHeldScancodes.contains(modifier.scancode), !gameKeys.contains(modifier.scancode) else {
            return []
        }
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Release modifier 0x\(String(modifier.scancode, radix: 16))"
        return [.key(scancode: modifier.scancode, isDown: false, modifiers: activeModifiers)]
    }

    private mutating func holdTappedModifiers(by holder: ModifierHolder) -> [InputEvent] {
        pointerButtonDownCount += 1
        let tapped = ToolbarModifierKey.allCases.filter { onScreenModifiers.contains($0.keyModifier) }
        return tapped.flatMap { beginHeldOnScreenModifier($0, by: holder) }
    }

    private mutating func releaseTappedModifiers(of holder: ModifierHolder) -> [InputEvent] {
        ToolbarModifierKey.allCases
            .filter { modifierHolders[$0]?.contains(holder) == true }
            .flatMap { endHeldOnScreenModifier($0, by: holder) }
    }

    mutating func applyingTappedModifiers(to events: [InputEvent]) -> [InputEvent] {
        var result: [InputEvent] = []
        for event in events {
            switch event {
            case let .pointerButton(button, isDown: true, _, _):
                result += holdTappedModifiers(by: .pointer(button)) + [event]
            case let .pointerButton(button, isDown: false, _, _):
                result += [event] + releaseTappedModifiers(of: .pointer(button))
            case .device(.pencil(.down)):
                result += holdTappedModifiers(by: .pencil) + [event]
            case .device(.pencil(.up)), .device(.pencil(.cancel)):
                result += [event] + releaseTappedModifiers(of: .pencil)
            case .pointerMove, .scroll, .key, .dictatedText, .typedText, .systemAction, .contentZoom, .device:
                result.append(event)
            }
        }
        return result
    }

    mutating func tapOnScreenKey(
        scancode: UInt16,
        extraModifiers: KeyModifiers = [],
        isRepeat: Bool = false
    ) -> [InputEvent] {
        if !isRepeat {
            tapModifiers[scancode] = onScreenModifiers
            modifiersAtPress[scancode] = activeModifiers
            onScreenModifiers = []
        }
        let persistentMods = activeModifiers
        let modifiers = persistentMods
            .intersection(modifiersAtPress[scancode, default: []])
            .union(tapModifiers[scancode, default: []])
            .union(extraModifiers)
        counters.keysPressedCount += 1
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Mac key 0x\(String(scancode, radix: 16))"
        return Self.drawnKeyTap(scancode, with: modifiers, after: persistentMods)
    }

    mutating func triggerShortcut(scancode: UInt16, modifiers: KeyModifiers) -> [InputEvent] {
        let persistentMods = activeModifiers
        onScreenModifiers = []
        counters.keysPressedCount += 1
        counters.keysReleasedCount += 1
        counters.lastEventSummary = "Shortcut 0x\(String(scancode, radix: 16))"
        return Self.drawnKeyTap(scancode, with: modifiers, after: persistentMods)
    }

    private static func drawnKeyTap(
        _ scancode: UInt16,
        with modifiers: KeyModifiers,
        after heldModifiers: KeyModifiers
    ) -> [InputEvent] {
        let names = KeyName(drawnKey: scancode)
        return [
            .key(scancode: scancode, isDown: true, modifiers: modifiers, names: names),
            .key(scancode: scancode, isDown: false, modifiers: heldModifiers, names: names)
        ]
    }

    mutating func recordEmittedEvents(_ events: [InputEvent]) {
        for event in events {
            switch event {
            case .pointerMove, .pointerButton, .device:
                counters.pointerEventsCount += 1
                counters.lastEventSummary = Self.describeEvent(event)
            case .scroll:
                counters.scrollEventsCount += 1
                counters.lastEventSummary = Self.describeEvent(event)
            case .systemAction, .contentZoom:
                counters.systemActionsCount += 1
                counters.lastEventSummary = Self.describeEvent(event)
            case .key, .dictatedText, .typedText:
                break
            }
        }
    }

    private static func describeEvent(_ event: InputEvent) -> LocalizedStringResource {
        switch event {
        case let .pointerMove(x, y):
            "Move (\(String(format: "%.2f", x)), \(String(format: "%.2f", y)))"
        case let .pointerButton(button, isDown, _, _):
            isDown ? "\(String(describing: button)) down" : "\(String(describing: button)) up"
        case let .scroll(dx, dy, _, _):
            "Scroll (\(String(format: "%.1f", dx)), \(String(format: "%.1f", dy)))"
        case let .key(scancode, isDown, _, _):
            isDown ? "Key down 0x\(String(scancode, radix: 16))" : "Key up 0x\(String(scancode, radix: 16))"
        case .dictatedText:
            "Dictated text"
        case .typedText:
            "Typed text"
        case let .systemAction(action):
            "Action \(String(describing: action))"
        case .device:
            "Touch"
        case let .contentZoom(phase, delta):
            "Zoom \(String(describing: phase)) (\(String(format: "%.2f", delta)))"
        }
    }
}
