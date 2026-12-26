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
        guard rawMask != 0 || !defaultToPrimary else {
            return [.left]
        }
        return Set(MouseButton.allCases.filter { rawMask & (1 << Int($0.rawValue)) != 0 })
    }

    static func pointerMoveEvent(
        location: CGPoint,
        in bounds: CGSize,
        cursor: inout PredictedCursorState,
        isFromMouse: Bool = true,
        follow: PictureFollow = .pointer
    ) -> InputEvent {
        let width = max(bounds.width, 1)
        let height = max(bounds.height, 1)
        let next = cursor.applyAbsolutePosition(
            normalizedX: location.x / width,
            normalizedY: location.y / height,
            isFromMouse: isFromMouse,
            follow: follow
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
    private(set) var surface = ScreenSurface.trackpad
    var takenButtons: Set<MouseButton> = []
    private var releasedWhileHeld: Set<MouseButton> = []

    mutating func handleIndirectPointerBegan(
        location: CGPoint,
        in bounds: CGSize,
        buttons: Set<MouseButton>,
        on surface: ScreenSurface = .trackpad,
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        self.surface = surface
        releasedWhileHeld = buttons.intersection(takenButtons)
        var events: [InputEvent] = [
            PhysicalPointerClassifier.pointerMoveEvent(
                location: location,
                in: bounds,
                cursor: &cursor,
                follow: surface == .picture ? .none : .pointer
            )
        ]
        let free = buttons.subtracting(takenButtons).sorted { $0.rawValue < $1.rawValue }
        for button in free where heldButtons.insert(button).inserted {
            events.append(PhysicalPointerClassifier.mouseButtonEvent(button: button, isDown: true, cursor: cursor))
        }
        return events
    }

    mutating func handleIndirectPointerMoved(
        location: CGPoint,
        in bounds: CGSize,
        activeButtons: Set<MouseButton>?,
        on surface: ScreenSurface = .trackpad,
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        var events: [InputEvent] = [
            PhysicalPointerClassifier.pointerMoveEvent(
                location: location,
                in: bounds,
                cursor: &cursor,
                follow: surface == .picture ? .mouse : .pointer
            )
        ]
        if let activeButtons {
            releasedWhileHeld.formIntersection(activeButtons)
            releasedWhileHeld.formUnion(activeButtons.subtracting(heldButtons).intersection(takenButtons))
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
        on surface: ScreenSurface = .trackpad,
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        _ = PhysicalPointerClassifier.pointerMoveEvent(
            location: location,
            in: bounds,
            cursor: &cursor,
            follow: surface == .picture ? .none : .pointer
        )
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
