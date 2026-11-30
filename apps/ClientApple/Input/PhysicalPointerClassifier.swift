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

    static func pointerMoveEvent(
        location: CGPoint,
        in bounds: CGSize,
        cursor: inout PredictedCursorState
    ) -> InputEvent {
        let width = max(bounds.width, 1)
        let height = max(bounds.height, 1)
        let next = cursor.applyAbsolutePosition(
            normalizedX: location.x / width,
            normalizedY: location.y / height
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
