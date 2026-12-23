import Foundation

struct KeyTouchEngine: Equatable, Sendable {
    static let holdDelay: TimeInterval = 0.28
    static let repeatDelay: TimeInterval = 0.4
    static let repeatInterval: TimeInterval = 0.06

    enum Effect: Equatable, Sendable {
        case press(MacKeyboardView.Role)
        case repeatPress(MacKeyboardView.Role)
        case hold(ToolbarHoldAction)
        case release(ToolbarModifierKey)
        case mouseButton(isDown: Bool)
    }

    struct Context: Equatable, Sendable {
        var holdAction = ToolbarHoldAction.none
        var isLatched = false
        var isMouseButton = false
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
        let context: Context
        let start: TimeInterval
        var phase = Phase.waiting
        var deadline: TimeInterval?
        var isUsed = false

        var heldModifier: ToolbarModifierKey? {
            guard phase == .held, case let .modifier(modifier) = context.holdAction else {
                return nil
            }
            return modifier
        }
    }

    private var touches: [Touch] = []
    private var isFunctionLatched = false
    private(set) var isFunctionLocked = false

    var layer: MacKeyboardView.Layer {
        isFunctionLatched || isFunctionLocked || touches.contains { $0.key.role == .function } ? .function : .base
    }

    var pressedKeyIDs: Set<String> {
        Set(touches.filter { $0.phase != .finished }.map(\.key.id))
    }

    var nextDeadline: TimeInterval? {
        touches.compactMap(\.deadline).min()
    }

    mutating func toggleFunctionLock() {
        isFunctionLocked.toggle()
        isFunctionLatched = false
    }

    mutating func typeWaitingKeys() -> [Effect] {
        var effects: [Effect] = []
        for index in touches.indices where touches[index].phase == .waiting && !touches[index].key.changesOtherKeys {
            touches[index].phase = .finished
            touches[index].deadline = nil
            effects += press(touches[index].key)
        }
        return effects
    }

    mutating func began(
        id: Int,
        key: MacKeyboardView.Key,
        context: Context = Context(),
        at time: TimeInterval
    ) -> [Effect] {
        var effects = typeWaitingKeys()
        var touch = Touch(id: id, key: key, context: context, start: time)
        if !touch.key.changesOtherKeys {
            for index in touches.indices where touches[index].key.changesOtherKeys {
                touches[index].isUsed = true
            }
        }
        if touches.contains(where: { $0.phase == .mouseButton && $0.key.cap == key.cap }) {
            touch.phase = .finished
        } else if context.isMouseButton {
            touch.phase = .mouseButton
            effects.append(.mouseButton(isDown: true))
        } else if key.repeatsWhileHeld {
            touch.phase = .repeating
            touch.deadline = time + Self.repeatDelay
            effects += press(key)
        } else if key.modifier != nil, case .modifier = context.holdAction {
            touches.append(touch)
            return effects + hold(at: touches.endIndex - 1)
        } else if context.holdAction != .none {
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
                effects.append(.repeatPress(touches[index].key.role))
            } else {
                effects += hold(at: index)
            }
        }
        return effects
    }

    mutating func ended(id: Int, isOnKey: Bool, didUsePointer: Bool = false, at time: TimeInterval) -> [Effect] {
        guard let index = touches.firstIndex(where: { $0.id == id }) else {
            return []
        }
        let isModifying = touches[index].key.changesOtherKeys || touches[index].heldModifier != nil
        let typed = isModifying ? typeWaitingKeys() : []
        let touch = touches.remove(at: index)
        let isShort = time - touch.start < Self.holdDelay
        let isTap = isOnKey && !touch.isUsed && !didUsePointer
        switch touch.phase {
        case .waiting where touch.key.role == .function && isTap && !isShort:
            isFunctionLatched = false
            isFunctionLocked = false
            return typed
        case .waiting:
            return typed + (isTap || (isOnKey && !touch.key.changesOtherKeys) ? press(touch.key) : [])
        case .held:
            let holdsItself = touch.heldModifier?.keyModifier == touch.key.modifier
            let latches = touch.key.changesOtherKeys && isTap && isShort && !(touch.context.isLatched && holdsItself)
            return typed + release(touch) + (latches ? [.press(touch.key.role)] : [])
        case .mouseButton:
            return [.mouseButton(isDown: false)]
        case .repeating, .finished:
            return typed
        }
    }

    mutating func cancelAll() -> [Effect] {
        var effects: [Effect] = []
        while let touch = touches.popLast() {
            effects += touch.phase == .mouseButton ? [.mouseButton(isDown: false)] : release(touch)
        }
        return effects
    }

    private mutating func hold(at index: Int) -> [Effect] {
        let action = touches[index].context.holdAction
        let isAlreadyHeld = touches.contains { $0.heldModifier != nil && $0.context.holdAction == action }
        touches[index].phase = .held
        touches[index].deadline = nil
        if touches[index].heldModifier == nil {
            isFunctionLatched = false
        }
        return isAlreadyHeld ? [] : [.hold(action)]
    }

    private func release(_ touch: Touch) -> [Effect] {
        guard let modifier = touch.heldModifier,
              !touches.contains(where: { $0.heldModifier == modifier })
        else {
            return []
        }
        return [.release(modifier)]
    }

    private mutating func press(_ key: MacKeyboardView.Key) -> [Effect] {
        if key.role == .function {
            isFunctionLatched = !isFunctionLatched && !isFunctionLocked
            isFunctionLocked = false
            return []
        }
        if key.modifier == nil {
            isFunctionLatched = false
        }
        return [.press(key.role)]
    }
}
