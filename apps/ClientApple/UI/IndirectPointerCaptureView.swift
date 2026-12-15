import CoreProtocol
import UIKit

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
    var accessibilityHostName: String
    var isRelativeTrackpadModeActive: Bool {
        didSet {
            if oldValue != isRelativeTrackpadModeActive {
                cancelActiveDirectTouchesForModeSwitch(wasRelativeTrackpad: oldValue)
                syncAccessibility()
            }
        }
    }

    private(set) var pinchPhase: PinchZoomPhase = .idle
    var directTouchIdentifiers: [ObjectIdentifier: Int] = [:]
    var suppressedDirectTouches: Set<ObjectIdentifier> = []
    var nextDirectTouchID = 1
    var activeDirectTouchSurfaceRevision: UInt64?
    var activeDragSurfaceRevision: UInt64?
    var isDragPriorityTouchSequence = false
    var relativeHoldTimer: Timer?
    let relativeHoldFeedback = UIImpactFeedbackGenerator(style: .medium)
    let relativeReleaseFeedback = UIImpactFeedbackGenerator(style: .light)
    private(set) lazy var pinchGestureRecognizer = UIPinchGestureRecognizer(
        target: self,
        action: #selector(handleScreenPinch(_:))
    )

    init(
        store: WorkspaceStore,
        isRelativeTrackpadModeActive: Bool = false,
        hostName: String = ""
    ) {
        self.store = store
        accessibilityHostName = hostName
        self.isRelativeTrackpadModeActive = isRelativeTrackpadModeActive
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        clipsToBounds = true
        backgroundColor = .clear
        installSurfaceGestures()
        syncAccessibility()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for IndirectPointerCaptureUIView")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        let (directTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
            let (location, size) = mappedPointerCoordinates(for: indirect.location(in: self))
            let buttons = PhysicalPointerClassifier.buttons(
                fromRawMask: event?.buttonMask.rawValue ?? 0,
                defaultToPrimary: true
            )
            store.enqueueIndirectPointerBegan(location: location, in: size, buttons: buttons)
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        if isRelativeTrackpadModeActive {
            handleRelativeTrackpadTouchesBegan(directTouches, timestamp: timestamp)
        } else {
            handleDirectTouchesBegan(directTouches, timestamp: timestamp)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        let (directTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
            let (location, size) = mappedPointerCoordinates(for: indirect.location(in: self))
            let rawMask = event?.buttonMask.rawValue ?? 0
            let activeButtons: Set<MouseButton>? = rawMask == 0
                ? nil
                : PhysicalPointerClassifier.buttons(fromRawMask: rawMask, defaultToPrimary: false)
            store.enqueueIndirectPointerMoved(location: location, in: size, activeButtons: activeButtons)
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        if isRelativeTrackpadModeActive {
            handleRelativeTrackpadTouchesMoved(directTouches, timestamp: timestamp)
        } else {
            handleDirectTouchesMoved(directTouches, timestamp: timestamp)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        let (directTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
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
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        if isRelativeTrackpadModeActive {
            handleRelativeTrackpadTouchesEnded(directTouches, timestamp: timestamp)
        } else {
            handleDirectTouchesEnded(directTouches, timestamp: timestamp)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        let (directTouches, indirectTouches) = partitionTouches(touches)
        if !indirectTouches.isEmpty {
            store.enqueueCancelIndirectPointerButtons()
        }
        if isRelativeTrackpadModeActive {
            handleRelativeTrackpadTouchesCancelled(directTouches)
        } else {
            handleDirectTouchesCancelled(directTouches)
        }
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
        .none
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            invalidateRelativeHoldTimer()
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinchGestureRecognizer,
           shouldBlockPinch(touchCount: pinchGestureRecognizer.numberOfTouches) {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    private func installSurfaceGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleIndirectHover(_:)))
        addGestureRecognizer(hover)
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.allowedTouchTypes = []
        addGestureRecognizer(scrollPan)
        pinchGestureRecognizer.cancelsTouchesInView = false
        pinchGestureRecognizer.delegate = self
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
                  touchCount <= 2,
                  directTouchIdentifiers.count < 3,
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

    private func shouldBlockPinch(touchCount: Int) -> Bool {
        if touchCount > 2 || directTouchIdentifiers.count >= 3 {
            return true
        }
        if isRelativeTrackpadModeActive {
            return hasRelativeDragPinchPriority || store.trackpadEngine.blocksPinch
        }
        return store.pictureTouchEngine.blocksPinch
    }

    private func beginPinch(at location: CGPoint, touchCount: Int, canZoom: Bool) {
        if isRelativeTrackpadModeActive, hasRelativeDragPinchPriority {
            isDragPriorityTouchSequence = true
            pinchPhase = .idle
            return
        }
        guard canZoom,
              !shouldBlockPinch(touchCount: touchCount),
              bounds.width > 0,
              bounds.height > 0
        else {
            pinchPhase = .idle
            return
        }
        if isRelativeTrackpadModeActive {
            suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: true)
        } else {
            suppressAndCancelDirectPictureTouches()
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

extension IndirectPointerCaptureUIView: UIGestureRecognizerDelegate {}

private extension IndirectPointerCaptureUIView {
    func handleDirectTouchesBegan(_ directTouches: [UITouch], timestamp: TimeInterval) {
        guard !directTouches.isEmpty else {
            return
        }
        store.cancelScrollMomentum(emitEndedIfDispatched: true)
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        if directTouchIdentifiers.isEmpty {
            guard pinchPhase == .idle,
                  store.isWorkspaceFocused,
                  store.isEffectiveInputEnabled,
                  let readyRevision = store.readyInputSurfaceRevision
            else {
                suppressDirectTouches(directTouches)
                return
            }
            activeDirectTouchSurfaceRevision = readyRevision
        } else if pinchPhase != .idle
            || !store.isWorkspaceFocused
            || !store.isEffectiveInputEnabled
            || activeDirectTouchSurfaceRevision == nil
            || activeDirectTouchSurfaceRevision != currentOutcomeRevision {
            suppressDirectTouches(directTouches)
            suppressAndCancelDirectPictureTouches(emitScrollCancel: false)
            return
        }
        let wasDragging = store.pictureTouchEngine.isDragging
        let dragRevision = activeDragSurfaceRevision
        let samples = makeDirectSamples(from: directTouches)
        let output = store.pictureTouchEngine.touchesBegan(
            samples,
            at: timestamp,
            containerSize: bounds.size,
            cursor: &store.cursorState
        )
        if wasDragging, !store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = nil
            dispatchDirectTouchEndOutput(output, wasDragging: true, dragRevision: dragRevision)
        } else {
            store.enqueueTrackpadOutput(output, scrollSource: .directPicture)
        }
    }

    func handleDirectTouchesMoved(_ directTouches: [UITouch], timestamp: TimeInterval) {
        let activeDirect = directTouches.filter { !suppressedDirectTouches.contains(ObjectIdentifier($0)) }
        guard !activeDirect.isEmpty else {
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = activeDirectTouchSurfaceRevision != nil
            && activeDirectTouchSurfaceRevision == currentOutcomeRevision
        guard pinchPhase == .idle,
              store.isWorkspaceFocused,
              store.isEffectiveInputEnabled,
              surfaceMatches
        else {
            suppressDirectTouches(activeDirect)
            suppressAndCancelDirectPictureTouches(emitScrollCancel: surfaceMatches)
            return
        }
        let wasDragging = store.pictureTouchEngine.isDragging
        let samples = makeDirectSamples(from: activeDirect)
        let output = store.pictureTouchEngine.touchesMoved(
            samples,
            at: timestamp,
            containerSize: bounds.size,
            videoSize: store.videoRenderer.videoSize,
            cursor: &store.cursorState
        )
        if !wasDragging, store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = activeDirectTouchSurfaceRevision ?? store.readyInputSurfaceRevision
        }
        store.enqueueTrackpadOutput(output, scrollSource: .directPicture)
    }

    func handleDirectTouchesEnded(_ directTouches: [UITouch], timestamp: TimeInterval) {
        guard !directTouches.isEmpty else {
            return
        }
        let sequenceRevision = activeDirectTouchSurfaceRevision
        let unsuppressed = extractUnsuppressedDirectTouches(from: directTouches)
        let samples = makeDirectSamples(from: unsuppressed)
        removeDirectIdentifiers(for: directTouches)
        guard !samples.isEmpty else {
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        guard let sequenceRevision, sequenceRevision == currentOutcomeRevision else {
            suppressAndCancelDirectPictureTouches(emitScrollCancel: false)
            return
        }
        let wasDragging = store.pictureTouchEngine.isDragging
        let dragRevision = activeDragSurfaceRevision
        let allowDragLiftMove = store.isWorkspaceFocused
            && store.isEffectiveInputEnabled
            && store.readyInputSurfaceRevision != nil
        let output = store.pictureTouchEngine.touchesEnded(
            samples,
            at: timestamp,
            containerSize: bounds.size,
            videoSize: store.videoRenderer.videoSize,
            cursor: &store.cursorState,
            allowDragLiftMove: allowDragLiftMove
        )
        if !store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = nil
        }
        dispatchDirectTouchEndOutput(output, wasDragging: wasDragging, dragRevision: dragRevision)
    }

    func handleDirectTouchesCancelled(_ directTouches: [UITouch]) {
        guard !directTouches.isEmpty else {
            return
        }
        let sequenceRevision = activeDirectTouchSurfaceRevision
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = sequenceRevision != nil && sequenceRevision == currentOutcomeRevision
        for touch in directTouches {
            suppressedDirectTouches.remove(ObjectIdentifier(touch))
        }
        removeDirectIdentifiers(for: directTouches)
        activeDragSurfaceRevision = nil
        let output = store.pictureTouchEngine.cancelActiveTouches(
            cursor: &store.cursorState,
            emitScrollCancel: surfaceMatches
        )
        store.dispatchCancelledTouchOutput(output, scrollSource: .directPicture)
    }

    func dispatchDirectTouchEndOutput(
        _ output: TrackpadGestureOutput,
        wasDragging: Bool,
        dragRevision: UInt64?
    ) {
        guard wasDragging else {
            store.enqueueTrackpadOutput(output, scrollSource: .directPicture)
            return
        }
        var ordinaryEvents: [InputEvent] = []
        var releaseEvents: [InputEvent] = []
        for event in output.events {
            if case .pointerButton(_, isDown: false, _, _) = event {
                releaseEvents.append(event)
            } else {
                ordinaryEvents.append(event)
            }
        }
        if !ordinaryEvents.isEmpty {
            store.enqueueTrackpadOutput(
                TrackpadGestureOutput(events: ordinaryEvents, haptic: nil),
                scrollSource: .directPicture
            )
        }
        store.enqueueButtonReleases(releaseEvents, preferredSurfaceRevision: dragRevision)
    }

    func partitionTouches(_ touches: Set<UITouch>) -> (direct: [UITouch], indirect: [UITouch]) {
        var direct: [UITouch] = []
        var indirect: [UITouch] = []
        for touch in touches {
            let kind: PointerTouchKind = switch touch.type {
            case .indirectPointer:
                .indirectPointer
            case .pencil:
                .pencil
            default:
                .directTouch
            }
            if PhysicalPointerClassifier.classify(touchKind: kind) == .physicalMouse {
                indirect.append(touch)
            } else {
                direct.append(touch)
            }
        }
        return (direct, indirect)
    }
}
