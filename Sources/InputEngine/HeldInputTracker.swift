import CoreProtocol
import Foundation

public struct HeldInputTracker: Equatable, Sendable {
    public private(set) var heldKeys: Set<UInt16> = []
    public private(set) var activeModifiers: KeyModifiers = []
    public private(set) var heldMouseButtons: Set<MouseButton> = []
    public private(set) var lastPointerX: Double = 0
    public private(set) var lastPointerY: Double = 0

    public init() {}

    public var hasHeldInputs: Bool {
        !heldKeys.isEmpty || !heldMouseButtons.isEmpty || !activeModifiers.isEmpty
    }

    public mutating func translate(_ event: InputEvent, bounds: DisplayBounds) -> [InjectedHIDAction] {
        switch event {
        case let .pointerMove(normalizedX, normalizedY):
            let coords = bounds.point(normalizedX: normalizedX, normalizedY: normalizedY)
            return translatePointerMove(x: coords.x, y: coords.y)
        case let .pointerButton(button, isDown, normalizedX, normalizedY):
            let coords = bounds.point(normalizedX: normalizedX, normalizedY: normalizedY)
            return translatePointerButton(button: button, isDown: isDown, x: coords.x, y: coords.y)
        case .scroll, .key, .dictatedText, .systemAction, .contentZoom:
            return translateNonPointer(event)
        }
    }

    public mutating func translate(
        _ event: InputEvent,
        mappedPoint: GlobalPointerPoint?
    ) -> [InjectedHIDAction] {
        switch event {
        case .pointerMove:
            guard let mappedPoint else { return [] }
            return translatePointerMove(x: mappedPoint.x, y: mappedPoint.y)
        case let .pointerButton(button, isDown, _, _):
            guard let mappedPoint else { return [] }
            return translatePointerButton(button: button, isDown: isDown, x: mappedPoint.x, y: mappedPoint.y)
        case let .scroll(deltaX, deltaY, isPrecise, _):
            return [.scroll(
                deltaX: Double(deltaX),
                deltaY: Double(deltaY),
                isPrecise: isPrecise,
                location: mappedPoint
            )]
        case .key, .dictatedText, .systemAction, .contentZoom:
            return translateNonPointer(event)
        }
    }

    private mutating func translatePointerMove(x: Double, y: Double) -> [InjectedHIDAction] {
        lastPointerX = x
        lastPointerY = y
        if let dragButton = primaryHeldMouseButton {
            return [.mouseDragged(button: dragButton, x: x, y: y)]
        }
        return [.mouseMove(x: x, y: y)]
    }

    private mutating func translatePointerButton(
        button: MouseButton,
        isDown: Bool,
        x: Double,
        y: Double
    ) -> [InjectedHIDAction] {
        lastPointerX = x
        lastPointerY = y
        if isDown {
            heldMouseButtons.insert(button)
        } else {
            heldMouseButtons.remove(button)
        }
        return [.mouseButton(button: button, isDown: isDown, x: x, y: y)]
    }

    private mutating func translateNonPointer(_ event: InputEvent) -> [InjectedHIDAction] {
        switch event {
        case let .scroll(deltaX, deltaY, isPrecise, _):
            return [.scroll(deltaX: Double(deltaX), deltaY: Double(deltaY), isPrecise: isPrecise)]
        case let .key(scancode, isDown, modifiers):
            if isDown {
                heldKeys.insert(scancode)
            } else {
                heldKeys.remove(scancode)
            }
            activeModifiers = modifiers
            return [.key(scancode: scancode, isDown: isDown, modifiers: modifiers)]
        case let .dictatedText(rawText):
            let sanitized = Self.stripLineBreaks(rawText)
            return sanitized.isEmpty ? [] : [.unicodeText(sanitized)]
        case .systemAction(.showApps):
            return [.openAppsView]
        case let .systemAction(action):
            guard let shortcut = SystemShortcutTable.systemShortcut(for: action) else {
                return []
            }
            var actions: [InjectedHIDAction] = [
                .key(scancode: shortcut.scancode, isDown: true, modifiers: shortcut.modifiers),
                .key(scancode: shortcut.scancode, isDown: false, modifiers: shortcut.modifiers)
            ]
            if !shortcut.modifiers.isEmpty {
                actions.append(.modifierFlags([]))
            }
            return actions
        case .pointerMove, .pointerButton, .contentZoom:
            return []
        }
    }

    public mutating func releaseAllActions() -> [InjectedHIDAction] {
        var actions: [InjectedHIDAction] = []
        for button in heldMouseButtons.sorted(by: { $0.rawValue < $1.rawValue }) {
            actions.append(.mouseButton(button: button, isDown: false, x: lastPointerX, y: lastPointerY))
        }
        for scancode in heldKeys.sorted() {
            actions.append(.key(scancode: scancode, isDown: false, modifiers: []))
        }
        if !activeModifiers.isEmpty {
            actions.append(.modifierFlags([]))
        }
        heldMouseButtons.removeAll()
        heldKeys.removeAll()
        activeModifiers = []
        return actions
    }

    public static func stripLineBreaks(_ text: String) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            scalar != "\r" && scalar != "\n"
        }
        return String(String.UnicodeScalarView(filtered))
    }

    private var primaryHeldMouseButton: MouseButton? {
        if heldMouseButtons.contains(.left) {
            return .left
        }
        if heldMouseButtons.contains(.right) {
            return .right
        }
        if heldMouseButtons.contains(.middle) {
            return .middle
        }
        return nil
    }
}
