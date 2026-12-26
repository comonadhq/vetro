import CoreProtocol
import UIKit

struct ActivePinchState: Equatable, Sendable {
    let startScale: CGFloat
    let startViewportOffset: CGPoint
    let anchorHostPoint: CGPoint
    var lastValidLocation: CGPoint
    var hasMultiTouchContacts: Bool
}

enum PinchZoomPhase: Equatable, Sendable {
    case idle
    case active(ActivePinchState)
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

    var showsOwnArrow = false {
        didSet {
            if oldValue != showsOwnArrow {
                pointerInteraction.invalidate()
            }
        }
    }

    private(set) lazy var pointerInteraction = UIPointerInteraction(delegate: self)
    var pinchPhase: PinchZoomPhase = .idle
    var directTouchIdentifiers: [ObjectIdentifier: Int] = [:]
    var suppressedDirectTouches: Set<ObjectIdentifier> = []
    var pinchSuppressedLocations: [ObjectIdentifier: CGPoint] = [:]
    var pendingPinchSwipePromotion = false
    var activePinchSurfaceRevision: UInt64?
    var activeDirectTouchSurfaceRevision: UInt64?
    var activeDragSurfaceRevision: UInt64?
    var isDragPriorityTouchSequence = false
    var mode: VetroFunction?
    var dropTap: DropTap?
    private var touchedSize = CGSize.zero
    private var touchedOrigin = CGPoint.zero
    var relativeHoldTimer: Timer?
    let relativeHoldFeedback = UIImpactFeedbackGenerator(style: .medium)
    let relativeReleaseFeedback = UIImpactFeedbackGenerator(style: .light)
    let relativeLockFeedback = UIImpactFeedbackGenerator(style: .heavy)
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

    override func layoutSubviews() {
        super.layoutSubviews()
        guard touchedSize != bounds.size else {
            return
        }
        touchedSize = bounds.size
        if store.pictureTouchEngine.needsTheSameSize {
            suppressAndCancelDirectPictureTouches()
        }
    }

    func followTheOrigin() {
        let origin = convert(CGPoint.zero, to: nil)
        guard touchedOrigin != origin else {
            return
        }
        let step = CGVector(dx: touchedOrigin.x - origin.x, dy: touchedOrigin.y - origin.y)
        touchedOrigin = origin
        if !store.pictureTouchEngine.activeTouches.isEmpty {
            store.pictureTouchEngine.pictureMoved(by: step)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        store.showInputBlockNotice()
        let (directTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
            let (location, size) = mappedPointerCoordinates(for: indirect.location(in: self))
            let buttons = PhysicalPointerClassifier.buttons(
                fromRawMask: event?.buttonMask.rawValue ?? 0,
                defaultToPrimary: true
            )
            store.enqueueIndirectPointerBegan(location: location, in: size, buttons: buttons, on: .picture)
        }
        route(directTouches, event: event, phase: .began)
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
            store.enqueueIndirectPointerMoved(
                location: location,
                in: size,
                activeButtons: activeButtons,
                on: .picture
            )
        }
        route(directTouches, event: event, phase: .moved)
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
            store.enqueueIndirectPointerEnded(
                location: location,
                in: size,
                remainingButtons: remaining,
                on: .picture
            )
        }
        route(directTouches, event: event, phase: .ended)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        let (directTouches, indirectTouches) = partitionTouches(touches)
        if !indirectTouches.isEmpty {
            store.enqueueCancelIndirectPointerButtons()
        }
        route(directTouches, event: event, phase: .cancelled)
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
        .none
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            store.surfaceWentAway(.picture)
            invalidateRelativeHoldTimer()
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinchGestureRecognizer,
           shouldBlockPinch(touchCount: pinchGestureRecognizer.numberOfTouches) {
            if store.drawsWithPencil, !store.isPencilInUse {
                store.asksForTheDropFirst()
            }
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    private func installSurfaceGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleIndirectHover(_:)))
        hover.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        addGestureRecognizer(hover)
        let pencilHover = UIHoverGestureRecognizer(target: self, action: #selector(handlePencilHover(_:)))
        pencilHover.allowedTouchTypes = [UITouch.TouchType.pencil.rawValue as NSNumber]
        addGestureRecognizer(pencilHover)
        addInteraction(pointerInteraction)
        addInteraction(UIPencilInteraction(delegate: self))
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.allowedTouchTypes = []
        addGestureRecognizer(scrollPan)
        pinchGestureRecognizer.cancelsTouchesInView = false
        pinchGestureRecognizer.delegate = self
        addGestureRecognizer(pinchGestureRecognizer)
        addGestureRecognizer(ThumbRestRecognizer(surface: .picture) { [weak self] in self?.store })
    }

    @objc private func handleIndirectHover(_ recognizer: UIHoverGestureRecognizer) {
        hoverChanged(recognizer.state, at: recognizer.location(in: self), isPencil: false)
    }

    @objc private func handlePencilHover(_ recognizer: UIHoverGestureRecognizer) {
        pencilHovers(
            recognizer.state,
            at: recognizer.location(in: self),
            altitude: recognizer.altitudeAngle,
            azimuth: recognizer.azimuthAngle(in: self)
        )
    }

    func hoverChanged(_ state: UIGestureRecognizer.State, at point: CGPoint, isPencil: Bool) {
        let isHovering = state == .began || state == .changed
        if isPencil {
            store.pencilHovers(isNear: isHovering, on: .picture)
        }
        guard isHovering, store.isWorkspaceFocused else {
            return
        }
        let (location, size) = mappedPointerCoordinates(for: point)
        let event = PhysicalPointerClassifier.pointerMoveEvent(
            location: location,
            in: size,
            cursor: &store.cursorState,
            isFromMouse: !isPencil,
            follow: .mouse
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
    func route(_ touches: [UITouch], event: UIEvent?, phase: UITouch.Phase) {
        let owned = Dictionary(grouping: touches) { touch in
            phase == .began ? store.startTouch(touch, on: .picture) : store.owner(of: touch)
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        if phase == .began, meetsHeldButton(owned, at: timestamp) {
            return
        }
        followDropTap(touches, at: timestamp, phase: phase)
        for (owner, touches) in owned {
            switch owner {
            case .pencil: drawWithPencil(touches, event: event, phase: phase)
            case .simulatorFingers: moveSimulatorFingers(touches, phase: phase)
            case .picture: touchPicture(touches, at: timestamp, phase: phase)
            case .trackpad, .keys, .gamepad, nil: break
            }
        }
        if phase == .ended || phase == .cancelled {
            touches.forEach { store.endTouch($0) }
            suppressedDirectTouches.subtract(touches.map { ObjectIdentifier($0) })
            removePinchSuppressedDirectLocations(for: touches)
            removeDirectIdentifiers(for: touches)
        }
    }

    func touchPicture(_ touches: [UITouch], at timestamp: TimeInterval, phase: UITouch.Phase) {
        switch (phase, isRelativeTrackpadModeActive) {
        case (.began, true): handleRelativeTrackpadTouchesBegan(touches, timestamp: timestamp)
        case (.began, false): handleDirectTouchesBegan(touches, timestamp: timestamp)
        case (.ended, true): handleRelativeTrackpadTouchesEnded(touches, timestamp: timestamp)
        case (.ended, false): handleDirectTouchesEnded(touches, timestamp: timestamp)
        case (.cancelled, true): handleRelativeTrackpadTouchesCancelled(touches)
        case (.cancelled, false): handleDirectTouchesCancelled(touches)
        case (_, true): handleRelativeTrackpadTouchesMoved(touches, timestamp: timestamp)
        case (_, false): handleDirectTouchesMoved(touches, timestamp: timestamp)
        }
    }

    func handleDirectTouchesBegan(_ directTouches: [UITouch], timestamp: TimeInterval) {
        guard !directTouches.isEmpty else {
            return
        }
        if !store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = nil
        }
        guard !store.trackpadEngine.isKeyHoldingButton, !store.dropLockedItem() else {
            suppressDirectTouches(directTouches)
            return
        }
        store.pictureTouched()
        store.cancelScrollMomentum(emitEndedIfDispatched: true)
        if pinchPhase != .idle || pendingPinchSwipePromotion {
            handleDirectTouchesBeganDuringPinch(directTouches, timestamp: timestamp, isRelativeTrackpad: false)
            return
        }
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
        store.pausePictureMotion()
        let output = store.pictureTouchEngine.touchesBegan(
            samples,
            at: timestamp,
            containerSize: bounds.size,
            start: makeTouchStart(for: directTouches, at: timestamp),
            isLeftFree: store.isLeftButtonFree,
            cursor: &store.cursorState
        )
        if wasDragging, !store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = nil
            dispatchDirectTouchEndOutput(output, wasDragging: true, dragRevision: dragRevision)
        } else {
            store.forwardPictureTouch(output, at: timestamp)
        }
    }

    func handleDirectTouchesMoved(_ directTouches: [UITouch], timestamp: TimeInterval) {
        updatePinchSuppressedDirectLocations(for: directTouches)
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
            isLeftFree: store.isLeftButtonFree,
            cursor: &store.cursorState
        )
        if !wasDragging, store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = activeDirectTouchSurfaceRevision ?? store.readyInputSurfaceRevision
        }
        store.forwardPictureTouch(output, at: timestamp)
    }

    func handleDirectTouchesEnded(_ directTouches: [UITouch], timestamp: TimeInterval) {
        guard !directTouches.isEmpty else {
            return
        }
        let sequenceRevision = activeDirectTouchSurfaceRevision
        removePinchSuppressedDirectLocations(for: directTouches)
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
        let dragRevision = activeDragSurfaceRevision ?? sequenceRevision
        let allowDragLiftMove = store.isWorkspaceFocused
            && store.isEffectiveInputEnabled
            && store.readyInputSurfaceRevision != nil
        let output = store.pictureTouchEngine.touchesEnded(
            samples,
            at: timestamp,
            containerSize: bounds.size,
            videoSize: store.videoRenderer.videoSize,
            cursor: &store.cursorState,
            allowDragLiftMove: allowDragLiftMove,
            isLeftFree: store.isLeftButtonFree
        )
        if !store.pictureTouchEngine.isDragging {
            activeDragSurfaceRevision = nil
        }
        if store.pictureTouchEngine.start.rules == .content, allowDragLiftMove {
            store.forwardPictureTouch(output, at: timestamp)
        } else {
            dispatchDirectTouchEndOutput(output, wasDragging: wasDragging, dragRevision: dragRevision)
        }
    }

    func handleDirectTouchesCancelled(_ directTouches: [UITouch]) {
        guard !directTouches.isEmpty else {
            return
        }
        let sequenceRevision = activeDirectTouchSurfaceRevision
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = sequenceRevision != nil && sequenceRevision == currentOutcomeRevision
        removePinchSuppressedDirectLocations(for: directTouches)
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
}
