import CoreGraphics
import CoreProtocol
import Foundation

enum PointerTouchKind: Equatable, Sendable {
    case directTouch
    case indirectPointer
    case pencil
}

enum PointerControlClassification: Equatable, Sendable {
    case fingerTrackpad
    case physicalMouse
}

enum PhysicalPointerClassifier {
    static func classify(touchKind: PointerTouchKind) -> PointerControlClassification {
        switch touchKind {
        case .indirectPointer:
            .physicalMouse
        case .directTouch, .pencil:
            .fingerTrackpad
        }
    }

    static func buttons(fromRawMask rawMask: Int, defaultToPrimary: Bool) -> Set<MouseButton> {
        var result: Set<MouseButton> = []
        if rawMask & (1 << 0) != 0 {
            result.insert(.left)
        }
        if rawMask & (1 << 1) != 0 {
            result.insert(.right)
        }
        if rawMask & (1 << 2) != 0 {
            result.insert(.middle)
        }
        if result.isEmpty, defaultToPrimary {
            result.insert(.left)
        }
        return result
    }

    static func pointerMoveEvent(
        location: CGPoint,
        in bounds: CGSize,
        cursor: inout PredictedCursorState,
        isFromMouse: Bool = true
    ) -> InputEvent {
        let width = max(bounds.width, 1)
        let height = max(bounds.height, 1)
        let next = cursor.applyAbsolutePosition(
            normalizedX: location.x / width,
            normalizedY: location.y / height,
            isFromMouse: isFromMouse
        )
        return .pointerMove(normalizedX: Float(next.x), normalizedY: Float(next.y))
    }

    static func mouseButtonEvent(
        button: MouseButton,
        isDown: Bool,
        cursor: PredictedCursorState
    ) -> InputEvent {
        .pointerButton(
            button: button,
            isDown: isDown,
            normalizedX: Float(cursor.normalizedPosition.x),
            normalizedY: Float(cursor.normalizedPosition.y)
        )
    }

    static func mouseScrollEvent(deltaX: CGFloat, deltaY: CGFloat, isPrecise: Bool) -> InputEvent {
        .scroll(deltaX: Float(deltaX), deltaY: Float(deltaY), isPrecise: isPrecise)
    }
}

struct PhysicalPointerButtonTracker: Equatable, Sendable {
    private(set) var heldButtons: Set<MouseButton> = []
    private var releasedWhileHeld: Set<MouseButton> = []

    mutating func handleIndirectPointerBegan(
        location: CGPoint,
        in bounds: CGSize,
        buttons: Set<MouseButton>,
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        releasedWhileHeld.removeAll()
        var events: [InputEvent] = [
            PhysicalPointerClassifier.pointerMoveEvent(location: location, in: bounds, cursor: &cursor)
        ]
        for button in buttons.sorted(by: { $0.rawValue < $1.rawValue }) where heldButtons.insert(button).inserted {
            events.append(PhysicalPointerClassifier.mouseButtonEvent(button: button, isDown: true, cursor: cursor))
        }
        return events
    }

    mutating func handleIndirectPointerMoved(
        location: CGPoint,
        in bounds: CGSize,
        activeButtons: Set<MouseButton>?,
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        var events: [InputEvent] = [
            PhysicalPointerClassifier.pointerMoveEvent(location: location, in: bounds, cursor: &cursor)
        ]
        if let activeButtons {
            releasedWhileHeld.formIntersection(activeButtons)
            let newlyPressed = activeButtons.subtracting(heldButtons).subtracting(releasedWhileHeld)
            for button in newlyPressed.sorted(by: { $0.rawValue < $1.rawValue }) {
                heldButtons.insert(button)
                events.append(PhysicalPointerClassifier.mouseButtonEvent(button: button, isDown: true, cursor: cursor))
            }
            let newlyReleased = heldButtons.subtracting(activeButtons)
            for button in newlyReleased.sorted(by: { $0.rawValue < $1.rawValue }) {
                heldButtons.remove(button)
                events.append(PhysicalPointerClassifier.mouseButtonEvent(button: button, isDown: false, cursor: cursor))
            }
        }
        return events
    }

    mutating func handleIndirectPointerEnded(
        location: CGPoint,
        in bounds: CGSize,
        remainingButtons: Set<MouseButton>,
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        _ = PhysicalPointerClassifier.pointerMoveEvent(location: location, in: bounds, cursor: &cursor)
        releasedWhileHeld.formIntersection(remainingButtons)
        let released = heldButtons.subtracting(remainingButtons)
        var events: [InputEvent] = []
        for button in released.sorted(by: { $0.rawValue < $1.rawValue }) {
            heldButtons.remove(button)
            events.append(PhysicalPointerClassifier.mouseButtonEvent(button: button, isDown: false, cursor: cursor))
        }
        return events
    }

    mutating func releaseAllHeldButtons(cursor: PredictedCursorState) -> [InputEvent] {
        let sorted = heldButtons.sorted { $0.rawValue < $1.rawValue }
        releasedWhileHeld.formUnion(heldButtons)
        heldButtons.removeAll()
        return sorted.map { button in
            PhysicalPointerClassifier.mouseButtonEvent(button: button, isDown: false, cursor: cursor)
        }
    }
}
