import Foundation

struct KeyTouchEngine: Equatable, Sendable {
    static let holdDelay: TimeInterval = 0.28
    static let repeatDelay: TimeInterval = 0.4
    static let repeatInterval: TimeInterval = 0.06

    enum Effect: Equatable, Sendable {
        case press(MacKeyboardView.Role)
        case hold(ToolbarHoldAction)
        case release(ToolbarModifierKey)
        case mouseButton(isDown: Bool)
    }

    private enum Phase: Equatable {
        case waiting
        case repeating
        case held
        case mouseButton
        case finished
    }

    private struct Touch: Equatable {
        let id: Int
        let key: MacKeyboardView.Key
        let holdAction: ToolbarHoldAction
        var phase: Phase
        var deadline: TimeInterval?

        var holdsModifier: ToolbarModifierKey? {
            guard phase == .held, case let .modifier(modifier) = holdAction else {
                return nil
            }
            return modifier
        }

        var isModifierKey: Bool {
            key.modifier != nil || key.role == .function
        }
    }

    private var touches: [Touch] = []
    private var isFunctionLatched = false

    init(layer: MacKeyboardView.Layer = .base) {
        isFunctionLatched = layer == .function
    }

    var layer: MacKeyboardView.Layer {
        isFunctionLatched || touches.contains { $0.key.role == .function } ? .function : .base
    }

    var pressedKeyIDs: Set<String> {
        Set(touches.filter { $0.phase != .finished }.map(\.key.id))
    }

    var nextDeadline: TimeInterval? {
        touches.compactMap(\.deadline).min()
    }

    mutating func began(
        id: Int,
        key: MacKeyboardView.Key,
        holdAction: ToolbarHoldAction,
        isMouseButton: Bool,
        at time: TimeInterval
    ) -> [Effect] {
        var effects = settleWaitingTouches(before: key)
        var touch = Touch(id: id, key: key, holdAction: holdAction, phase: .waiting, deadline: nil)
        if isMouseButton {
            touch.phase = .mouseButton
            effects.append(.mouseButton(isDown: true))
        } else if key.repeatsWhileHeld {
            touch.phase = .repeating
            touch.deadline = time + Self.repeatDelay
            effects += press(key)
        } else if holdAction != .none {
            touch.deadline = time + Self.holdDelay
        }
        touches.append(touch)
        return effects
    }

    mutating func advance(to time: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        for index in touches.indices {
            guard let deadline = touches[index].deadline, deadline <= time else {
                continue
            }
            if touches[index].phase == .repeating {
                touches[index].deadline = time + Self.repeatInterval
                effects.append(.press(touches[index].key.role))
            } else {
                effects += hold(at: index)
            }
        }
        return effects
    }

    mutating func ended(id: Int, isOnKey: Bool) -> [Effect] {
        guard let index = touches.firstIndex(where: { $0.id == id }) else {
            return []
        }
        let touch = touches.remove(at: index)
        switch touch.phase {
        case .waiting:
            return isOnKey ? press(touch.key) : []
        case .held:
            return releaseEffects(for: touch)
        case .mouseButton:
            return [.mouseButton(isDown: false)]
        case .repeating, .finished:
            return []
        }
    }

    mutating func cancelAll() -> [Effect] {
        var effects: [Effect] = []
        while let touch = touches.popLast() {
            effects += touch.phase == .mouseButton ? [.mouseButton(isDown: false)] : releaseEffects(for: touch)
        }
        return effects
    }

    private mutating func settleWaitingTouches(before key: MacKeyboardView.Key) -> [Effect] {
        var effects: [Effect] = []
        let isModifierKey = key.modifier != nil || key.role == .function
        for index in touches.indices where touches[index].phase == .waiting {
            if !touches[index].isModifierKey {
                touches[index].phase = .finished
                touches[index].deadline = nil
                effects += press(touches[index].key)
            } else if touches[index].key.role == .function {
                touches[index].phase = .held
            } else if !isModifierKey, case .modifier = touches[index].holdAction {
                effects += hold(at: index)
            }
        }
        return effects
    }

    private mutating func hold(at index: Int) -> [Effect] {
        let action = touches[index].holdAction
        let isRepeatedModifier = touches.contains { touch in
            touch.holdsModifier != nil && touch.holdAction == action
        }
        touches[index].phase = .held
        touches[index].deadline = nil
        return isRepeatedModifier ? [] : [.hold(action)]
    }

    private func releaseEffects(for touch: Touch) -> [Effect] {
        guard let modifier = touch.holdsModifier,
              !touches.contains(where: { $0.holdsModifier == modifier })
        else {
            return []
        }
        return [.release(modifier)]
    }

    private mutating func press(_ key: MacKeyboardView.Key) -> [Effect] {
        if key.role == .function {
            isFunctionLatched.toggle()
            return []
        }
        if key.modifier == nil {
            isFunctionLatched = false
        }
        return [.press(key.role)]
    }
}
