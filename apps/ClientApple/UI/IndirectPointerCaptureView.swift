import CoreProtocol
import SwiftUI
import UIKit

struct IndirectPointerCaptureView: UIViewRepresentable {
    let store: WorkspaceStore

    func makeUIView(context _: Context) -> IndirectPointerCaptureUIView {
        IndirectPointerCaptureUIView(store: store)
    }

    func updateUIView(_ uiView: IndirectPointerCaptureUIView, context _: Context) {
        uiView.store = store
    }
}

@MainActor
final class IndirectPointerCaptureUIView: UIView {
    var store: WorkspaceStore

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        installIndirectPointerGestures()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for IndirectPointerCaptureUIView")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let indirect = touches.first(where: { $0.type == .indirectPointer }) else {
            return
        }
        let (location, size) = mappedPointerCoordinates(for: indirect.location(in: self))
        let buttons = PhysicalPointerClassifier.buttons(
            fromRawMask: event?.buttonMask.rawValue ?? 0,
            defaultToPrimary: true
        )
        store.enqueueIndirectPointerBegan(location: location, in: size, buttons: buttons)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard let indirect = touches.first(where: { $0.type == .indirectPointer }) else {
            return
        }
        let (location, size) = mappedPointerCoordinates(for: indirect.location(in: self))
        let rawMask = event?.buttonMask.rawValue ?? 0
        let activeButtons: Set<MouseButton>? = rawMask == 0
            ? nil
            : PhysicalPointerClassifier.buttons(fromRawMask: rawMask, defaultToPrimary: false)
        store.enqueueIndirectPointerMoved(location: location, in: size, activeButtons: activeButtons)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard let indirect = touches.first(where: { $0.type == .indirectPointer }) else {
            return
        }
        let (location, size) = mappedPointerCoordinates(for: indirect.location(in: self))
        let hasOtherActiveIndirect = (event?.allTouches ?? []).contains { candidate in
            candidate.type == .indirectPointer
                && !touches.contains(candidate)
                && candidate.phase != .ended
                && candidate.phase != .cancelled
        }
        let remaining: Set<MouseButton> = hasOtherActiveIndirect
            ? PhysicalPointerClassifier.buttons(
                fromRawMask: event?.buttonMask.rawValue ?? 0,
                defaultToPrimary: false
            )
            : []
        store.enqueueIndirectPointerEnded(location: location, in: size, remainingButtons: remaining)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        guard touches.contains(where: { $0.type == .indirectPointer }) else {
            return
        }
        store.enqueueCancelIndirectPointerButtons()
    }

    private func installIndirectPointerGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleIndirectHover(_:)))
        addGestureRecognizer(hover)
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.allowedTouchTypes = []
        addGestureRecognizer(scrollPan)
    }

    @objc private func handleIndirectHover(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed, store.isWorkspaceFocused else {
            return
        }
        let (location, size) = mappedPointerCoordinates(for: recognizer.location(in: self))
        let event = PhysicalPointerClassifier.pointerMoveEvent(
            location: location,
            in: size,
            cursor: &store.cursorState
        )
        store.enqueueTrackpadOutput(TrackpadGestureOutput(events: [event], haptic: nil))
    }

    @objc private func handleIndirectScroll(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed, store.isWorkspaceFocused else {
            return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let event = PhysicalPointerClassifier.mouseScrollEvent(
            deltaX: translation.x,
            deltaY: translation.y,
            isPrecise: true
        )
        store.enqueueTrackpadOutput(TrackpadGestureOutput(events: [event], haptic: nil))
    }

    private func mappedPointerCoordinates(for point: CGPoint) -> (location: CGPoint, size: CGSize) {
        let fitted = PredictedCursorState.fittedVideoRect(videoSize: store.videoRenderer.videoSize, in: bounds.size)
        guard fitted.width > 0, fitted.height > 0 else {
            return (point, bounds.size)
        }
        return (CGPoint(x: point.x - fitted.origin.x, y: point.y - fitted.origin.y), fitted.size)
    }
}
