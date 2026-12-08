import CoreProtocol
import Foundation

enum ToolbarKeyHoldEffect: Equatable, Sendable {
    case none
    case beginHeldModifier(ToolbarModifierKey)
    case endHeldModifier(ToolbarModifierKey)
    case triggerSystemAction(SystemAction)
    case triggerShortcut(ToolbarShortcutPreset)
    case performTap
}

struct ToolbarKeyHoldEngine: Equatable, Sendable {
    static let holdThreshold: Duration = .milliseconds(280)

    struct ActiveTouch: Equatable, Sendable {
        let keyID: String
        let holdAction: ToolbarHoldAction
        let deadline: ContinuousClock.Instant
        var hasTriggeredHold: Bool
    }

    private(set) var activeTouches: [String: ActiveTouch] = [:]

    var activeHeldModifiers: Set<ToolbarModifierKey> {
        var held: Set<ToolbarModifierKey> = []
        for touch in activeTouches.values where touch.hasTriggeredHold {
            if case let .modifier(modifier) = touch.holdAction {
                held.insert(modifier)
            }
        }
        return held
    }

    mutating func touchDown(
        keyID: String,
        holdAction: ToolbarHoldAction,
        at timestamp: ContinuousClock.Instant
    ) -> ToolbarKeyHoldEffect {
        activeTouches[keyID] = ActiveTouch(
            keyID: keyID,
            holdAction: holdAction,
            deadline: timestamp.advanced(by: Self.holdThreshold),
            hasTriggeredHold: false
        )
        return .none
    }

    mutating func evaluateHold(for keyID: String, at timestamp: ContinuousClock.Instant) -> ToolbarKeyHoldEffect {
        guard var touch = activeTouches[keyID],
              !touch.hasTriggeredHold,
              touch.holdAction != .none,
              timestamp >= touch.deadline
        else {
            return .none
        }
        let alreadyHeldModifier: Bool = if case let .modifier(modifier) = touch.holdAction {
            activeHeldModifiers.contains(modifier)
        } else {
            false
        }
        touch.hasTriggeredHold = true
        activeTouches[keyID] = touch
        switch touch.holdAction {
        case .none:
            return .none
        case let .modifier(modifier):
            return alreadyHeldModifier ? .none : .beginHeldModifier(modifier)
        case let .systemAction(action):
            return .triggerSystemAction(action)
        case let .shortcut(preset):
            return .triggerShortcut(preset)
        }
    }

    mutating func touchUp(keyID: String, insideBounds: Bool) -> ToolbarKeyHoldEffect {
        guard let touch = activeTouches.removeValue(forKey: keyID) else {
            return .none
        }
        if touch.hasTriggeredHold {
            if case let .modifier(modifier) = touch.holdAction, !activeHeldModifiers.contains(modifier) {
                return .endHeldModifier(modifier)
            }
            return .none
        }
        return insideBounds ? .performTap : .none
    }

    mutating func cancel(keyID: String) -> ToolbarKeyHoldEffect {
        guard let touch = activeTouches.removeValue(forKey: keyID) else {
            return .none
        }
        if touch.hasTriggeredHold,
           case let .modifier(modifier) = touch.holdAction,
           !activeHeldModifiers.contains(modifier) {
            return .endHeldModifier(modifier)
        }
        return .none
    }

    mutating func cancelAll() -> [ToolbarModifierKey] {
        let released = activeHeldModifiers.sorted { $0.rawValue < $1.rawValue }
        activeTouches.removeAll()
        return released
    }
}
