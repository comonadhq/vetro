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

enum PinchZoomPhase: Equatable, Sendable {
    case idle
    case active(
        startScale: CGFloat,
        anchorHostPoint: CGPoint,
        lastValidLocation: CGPoint,
        hasMultiTouchContacts: Bool
    )
}

@MainActor
final class IndirectPointerCaptureUIView: UIView {
    var store: WorkspaceStore
    private(set) var pinchPhase: PinchZoomPhase = .idle
    private(set) lazy var pinchGestureRecognizer = UIPinchGestureRecognizer(
        target: self,
        action: #selector(handleScreenPinch(_:))
    )

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        clipsToBounds = true
        backgroundColor = .clear
        installSurfaceGestures()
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

    private func installSurfaceGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleIndirectHover(_:)))
        addGestureRecognizer(hover)
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.allowedTouchTypes = []
        addGestureRecognizer(scrollPan)
        pinchGestureRecognizer.cancelsTouchesInView = false
        addGestureRecognizer(pinchGestureRecognizer)
    }

    @objc private func handleScreenPinch(_ recognizer: UIPinchGestureRecognizer) {
        handlePinch(
            state: recognizer.state,
            scale: recognizer.scale,
            location: recognizer.location(in: self),
            touchCount: recognizer.numberOfTouches
        )
    }

    func handlePinch(
        state: UIGestureRecognizer.State,
        scale: CGFloat,
        location: CGPoint,
        touchCount: Int
    ) {
        let canZoom = store.isSceneActive
            && !store.isModalPresented
            && !store.faceIDLockController.shouldBlockVideoFrames
        switch state {
        case .began:
            beginPinch(at: location, touchCount: touchCount, canZoom: canZoom)
        case .changed:
            guard canZoom,
                  case let .active(startScale, anchorHostPoint, lastValidLocation, hadMultiTouch) = pinchPhase
            else {
                pinchPhase = .idle
                return
            }
            let hasMultiTouch = hadMultiTouch || touchCount >= 2
            let effectiveLocation = (touchCount >= 2 || (!hasMultiTouch && touchCount == 0))
                ? location
                : lastValidLocation
            pinchPhase = .active(
                startScale: startScale,
                anchorHostPoint: anchorHostPoint,
                lastValidLocation: effectiveLocation,
                hasMultiTouchContacts: hasMultiTouch
            )
            applyPinchZoom(
                startScale: startScale,
                gestureScale: scale,
                anchorHostPoint: anchorHostPoint,
                location: effectiveLocation,
                settle: false
            )
        case .ended:
            if canZoom,
               case let .active(startScale, anchorHostPoint, lastValidLocation, _) = pinchPhase {
                applyPinchZoom(
                    startScale: startScale,
                    gestureScale: scale,
                    anchorHostPoint: anchorHostPoint,
                    location: touchCount >= 2 ? location : lastValidLocation,
                    settle: true
                )
            }
            pinchPhase = .idle
        case .cancelled, .failed, .possible:
            pinchPhase = .idle
        @unknown default:
            pinchPhase = .idle
        }
    }

    private func beginPinch(at location: CGPoint, touchCount: Int, canZoom: Bool) {
        guard canZoom, bounds.width > 0, bounds.height > 0 else {
            pinchPhase = .idle
            return
        }
        let anchorHostPoint = store.cursorState.normalizedPoint(
            for: location,
            in: bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        pinchPhase = .active(
            startScale: store.cursorState.zoomScale,
            anchorHostPoint: anchorHostPoint,
            lastValidLocation: location,
            hasMultiTouchContacts: touchCount >= 2
        )
    }

    private func applyPinchZoom(
        startScale: CGFloat,
        gestureScale: CGFloat,
        anchorHostPoint: CGPoint,
        location: CGPoint,
        settle: Bool
    ) {
        let rawScale = ClientZoomPolicy.pinchZoomScale(startScale: startScale, gestureScale: gestureScale)
        let targetScale = settle ? ClientZoomPolicy.settledPinchZoomScale(rawScale) : rawScale
        store.setZoomScale(
            targetScale,
            anchoringHostPoint: anchorHostPoint,
            at: location,
            in: bounds.size
        )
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

    func mappedPointerCoordinates(for point: CGPoint) -> (location: CGPoint, size: CGSize) {
        let normalized = store.cursorState.normalizedPoint(
            for: point,
            in: bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        return (normalized, CGSize(width: 1, height: 1))
    }
}
