import CoreProtocol
import SwiftUI
import UIKit

@MainActor
final class TrackpadControlUIView: UIView {
    var store: WorkspaceStore
    var previewTouch: UnitPoint? {
        didSet {
            setNeedsLayout()
        }
    }

    private var touchIdentifiers: [ObjectIdentifier: Int] = [:]
    private var suppressedFingerTouches: Set<ObjectIdentifier> = []
    private var activeFingerTouchSurfaceRevision: UInt64?
    private var activeContentPinchSurfaceRevision: UInt64?
    private var isDragPriorityTouchSequence = false
    private(set) var contentPinchTracker = ContentZoomPinchTracker()
    private(set) lazy var pinchGestureRecognizer = UIPinchGestureRecognizer(
        target: self,
        action: #selector(handleTrackpadPinch(_:))
    )
    let dotRenderer = TrackpadDotFieldRenderer()
    private var nextTouchID = 1
    private var holdTimer: Timer?
    private let holdFeedback = UIImpactFeedbackGenerator(style: .medium)
    private let releaseFeedback = UIImpactFeedbackGenerator(style: .light)

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(DeckPalette.trackpad.color)
        layer.cornerRadius = DeckMetrics.panelRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        dotRenderer.attach(to: self)
        installIndirectPointerGestures()
        syncAccessibility()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for TrackpadControlUIView")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        let (fingerTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
            let location = indirect.location(in: self)
            let size = bounds.size
            let buttons = PhysicalPointerClassifier.buttons(
                fromRawMask: event?.buttonMask.rawValue ?? 0,
                defaultToPrimary: true
            )
            store.enqueueIndirectPointerBegan(location: location, in: size, buttons: buttons)
        }
        if !fingerTouches.isEmpty {
            store.cancelScrollMomentum(emitEndedIfDispatched: true)
        }
        guard !fingerTouches.isEmpty else {
            return
        }
        guard store.isWorkspaceFocused, !contentPinchTracker.isActive else {
            suppressFingerTouches(fingerTouches)
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        if touchIdentifiers.isEmpty {
            guard let readyRevision = store.readyInputSurfaceRevision else {
                suppressFingerTouches(fingerTouches)
                return
            }
            activeFingerTouchSurfaceRevision = readyRevision
        } else if activeFingerTouchSurfaceRevision == nil
            || activeFingerTouchSurfaceRevision != currentOutcomeRevision {
            suppressFingerTouches(fingerTouches)
            suppressActiveFingers(emitScrollCancel: false)
            return
        }
        let samples = makeSamples(from: fingerTouches)
        guard !samples.isEmpty else {
            return
        }
        dotRenderer.touchesBegan(samples.map { (.finger($0.id), $0.location) })
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        let output = store.trackpadEngine.touchesBegan(
            samples,
            at: timestamp,
            surfaceSize: bounds.size,
            cursor: &store.cursorState
        )
        syncDragPinchPriority()
        scheduleHoldTimerIfNeeded()
        handleOutput(output)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        let (fingerTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
            let location = indirect.location(in: self)
            let size = bounds.size
            let rawMask = event?.buttonMask.rawValue ?? 0
            let activeButtons: Set<MouseButton>? = rawMask == 0
                ? nil
                : PhysicalPointerClassifier.buttons(fromRawMask: rawMask, defaultToPrimary: false)
            store.enqueueIndirectPointerMoved(location: location, in: size, activeButtons: activeButtons)
        }
        guard store.isWorkspaceFocused else {
            return
        }
        let activeFingers = fingerTouches.filter { !suppressedFingerTouches.contains(ObjectIdentifier($0)) }
        guard !activeFingers.isEmpty else {
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = activeFingerTouchSurfaceRevision != nil
            && activeFingerTouchSurfaceRevision == currentOutcomeRevision
        guard !contentPinchTracker.isActive, surfaceMatches else {
            suppressFingerTouches(activeFingers)
            if !surfaceMatches {
                suppressActiveFingers(emitScrollCancel: false)
            }
            return
        }
        let samples = makeSamples(from: activeFingers)
        guard !samples.isEmpty else {
            return
        }
        dotRenderer.touchesMoved(samples.map { (.finger($0.id), $0.location) })
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        let output = store.trackpadEngine.touchesMoved(
            samples,
            at: timestamp,
            surfaceSize: bounds.size,
            cursor: &store.cursorState
        )
        syncDragPinchPriority()
        handleOutput(output)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        let (fingerTouches, indirectTouches) = partitionTouches(touches)
        if let indirect = indirectTouches.first {
            let location = indirect.location(in: self)
            let size = bounds.size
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
        let sequenceRevision = activeFingerTouchSurfaceRevision
        let unsuppressedFingers = extractUnsuppressedFingers(from: fingerTouches)
        let samples = makeSamples(from: unsuppressedFingers)
        let dotIDs = dotTouchIDs(for: fingerTouches)
        removeIdentifiers(for: fingerTouches)
        dotRenderer.touchesEnded(dotIDs)
        cancelHoldTimerIfIdle()
        guard !samples.isEmpty else {
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        guard let sequenceRevision, sequenceRevision == currentOutcomeRevision else {
            suppressActiveFingers(emitScrollCancel: false)
            return
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        let output = store.trackpadEngine.touchesEnded(
            samples,
            at: timestamp,
            surfaceSize: bounds.size,
            cursor: &store.cursorState
        )
        handleOutput(output)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        let (fingerTouches, indirectTouches) = partitionTouches(touches)
        if !indirectTouches.isEmpty {
            store.enqueueCancelIndirectPointerButtons()
        }
        guard !fingerTouches.isEmpty else {
            return
        }
        let sequenceRevision = activeFingerTouchSurfaceRevision
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = sequenceRevision != nil && sequenceRevision == currentOutcomeRevision
        for touch in fingerTouches {
            suppressedFingerTouches.remove(ObjectIdentifier(touch))
        }
        let dotIDs = dotTouchIDs(for: fingerTouches)
        removeIdentifiers(for: fingerTouches)
        dotRenderer.touchesEnded(dotIDs)
        holdTimer?.invalidate()
        holdTimer = nil
        let output = store.trackpadEngine.cancelActiveTouches(
            cursor: &store.cursorState,
            emitScrollCancel: surfaceMatches
        )
        handleCancelledOutput(output)
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
        .none
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        dotRenderer.updateWindowAttachment(isAttached: window != nil)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let previewPoint = previewTouch.map { CGPoint(x: bounds.width * $0.x, y: bounds.height * $0.y) }
        dotRenderer.updateLayout(bounds: bounds, previewPoint: previewPoint)
    }

    private func installIndirectPointerGestures() {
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

    @objc private func handleTrackpadPinch(_ recognizer: UIPinchGestureRecognizer) {
        handleContentPinch(
            state: recognizer.state,
            scale: recognizer.scale,
            touchCount: recognizer.numberOfTouches
        )
        let isActivePinch = contentPinchTracker.isActive
            && (recognizer.state == .began || recognizer.state == .changed)
        let points = isActivePinch
            ? (0 ..< recognizer.numberOfTouches).map { recognizer.location(ofTouch: $0, in: self) }
            : []
        dotRenderer.syncPinchPoints(points, isBegan: recognizer.state == .began)
    }

    func handleContentPinch(
        state: UIGestureRecognizer.State,
        scale: CGFloat,
        touchCount: Int = 2
    ) {
        guard store.isWorkspaceFocused, store.isEffectiveInputEnabled else {
            resetContentPinch()
            return
        }
        if hasDragPinchPriority {
            isDragPriorityTouchSequence = true
            resetContentPinch()
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        if state == .began {
            guard !shouldBlockPinch(touchCount: touchCount),
                  let readyRevision = store.readyInputSurfaceRevision
            else {
                resetContentPinch()
                return
            }
            activeContentPinchSurfaceRevision = readyRevision
            suppressActiveFingers(emitScrollCancel: true)
        } else {
            let pinchRevision = activeContentPinchSurfaceRevision
            if state == .ended || state == .cancelled || state == .failed {
                activeContentPinchSurfaceRevision = nil
            }
            guard let pinchRevision, pinchRevision == currentOutcomeRevision else {
                resetContentPinch()
                return
            }
            if state == .changed, touchCount > 2 || touchIdentifiers.count >= 3 {
                let cancelled = contentPinchTracker.handlePinch(state: .cancelled, scale: scale)
                activeContentPinchSurfaceRevision = nil
                dotRenderer.endPinchTouches()
                if !cancelled.isEmpty {
                    store.enqueueTrackpadOutput(TrackpadGestureOutput(events: cancelled, haptic: nil))
                }
                return
            }
        }
        let events = contentPinchTracker.handlePinch(state: state, scale: scale)
        guard !events.isEmpty else {
            return
        }
        store.enqueueTrackpadOutput(TrackpadGestureOutput(events: events, haptic: nil))
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinchGestureRecognizer,
           shouldBlockPinch(touchCount: pinchGestureRecognizer.numberOfTouches) {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handleIndirectHover(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed, store.isWorkspaceFocused else {
            return
        }
        let location = recognizer.location(in: self)
        let event = PhysicalPointerClassifier.pointerMoveEvent(
            location: location,
            in: bounds.size,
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
}

extension TrackpadControlUIView: UIGestureRecognizerDelegate {}

private extension TrackpadControlUIView {
    var hasDragPinchPriority: Bool {
        isDragPriorityTouchSequence || store.trackpadEngine.isHoldCueArmed || store.trackpadEngine.isDragging
    }

    func shouldBlockPinch(touchCount: Int) -> Bool {
        hasDragPinchPriority
            || touchCount > 2
            || touchIdentifiers.count >= 3
            || store.trackpadEngine.blocksPinch
    }

    func syncDragPinchPriority() {
        if store.trackpadEngine.isHoldCueArmed || store.trackpadEngine.isDragging {
            isDragPriorityTouchSequence = true
        }
    }

    func scheduleHoldTimerIfNeeded() {
        holdTimer?.invalidate()
        guard touchIdentifiers.count == 1 else {
            holdTimer = nil
            return
        }
        holdFeedback.prepare()
        holdTimer = Timer.scheduledTimer(
            withTimeInterval: TrackpadGestureEngine.holdCueDurationSeconds,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else {
                    return
                }
                let output = self.store.trackpadEngine.evaluateHoldTimer(
                    at: CACurrentMediaTime(),
                    cursor: &self.store.cursorState
                )
                self.syncDragPinchPriority()
                self.handleOutput(output)
            }
        }
    }

    func cancelHoldTimerIfIdle() {
        if touchIdentifiers.isEmpty {
            holdTimer?.invalidate()
            holdTimer = nil
        }
    }

    func handleOutput(_ output: TrackpadGestureOutput, allowWhileUnfocused: Bool = false) {
        if let haptic = output.haptic {
            switch haptic {
            case .dragCueArmed:
                holdFeedback.impactOccurred()
                dotRenderer.triggerPulseAtActiveCentroid()
            case .dragEnded:
                releaseFeedback.impactOccurred()
            }
        }
        guard !output.events.isEmpty || output.momentumCoast != nil else {
            return
        }
        store.enqueueTrackpadOutput(output, allowWhileUnfocused: allowWhileUnfocused, scrollSource: .trackpad)
    }

    func partitionTouches(_ touches: Set<UITouch>) -> (finger: [UITouch], indirect: [UITouch]) {
        var finger: [UITouch] = []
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
                finger.append(touch)
            }
        }
        return (finger, indirect)
    }

    func makeSamples(from touches: [UITouch]) -> [TrackpadTouchSample] {
        touches.map { touch in
            let key = ObjectIdentifier(touch)
            let identifier: Int
            if let existing = touchIdentifiers[key] {
                identifier = existing
            } else {
                identifier = nextTouchID
                nextTouchID += 1
                touchIdentifiers[key] = identifier
            }
            return TrackpadTouchSample(id: identifier, location: touch.location(in: self))
        }
    }

    func dotTouchIDs(for touches: [UITouch]) -> [TrackpadDotTouchID] {
        touches.compactMap { touchIdentifiers[ObjectIdentifier($0)].map(TrackpadDotTouchID.finger) }
    }

    func removeIdentifiers(for touches: [UITouch]) {
        for touch in touches {
            touchIdentifiers.removeValue(forKey: ObjectIdentifier(touch))
        }
        if touchIdentifiers.isEmpty {
            isDragPriorityTouchSequence = false
            activeFingerTouchSurfaceRevision = nil
        }
    }

    func suppressFingerTouches(_ touches: [UITouch]) {
        for touch in touches {
            suppressedFingerTouches.insert(ObjectIdentifier(touch))
        }
    }

    func resetContentPinch() {
        activeContentPinchSurfaceRevision = nil
        contentPinchTracker.reset()
        dotRenderer.endPinchTouches()
    }

    func extractUnsuppressedFingers(from touches: [UITouch]) -> [UITouch] {
        var unsuppressed: [UITouch] = []
        for touch in touches {
            let key = ObjectIdentifier(touch)
            if suppressedFingerTouches.remove(key) == nil, touchIdentifiers[key] != nil {
                unsuppressed.append(touch)
            }
        }
        return unsuppressed
    }

    func suppressActiveFingers(emitScrollCancel: Bool) {
        store.cancelScrollMomentum(emitEndedIfDispatched: true)
        for key in touchIdentifiers.keys {
            suppressedFingerTouches.insert(key)
        }
        touchIdentifiers.removeAll()
        isDragPriorityTouchSequence = false
        activeFingerTouchSurfaceRevision = nil
        dotRenderer.endAllTouches()
        holdTimer?.invalidate()
        holdTimer = nil
        let cancelled = store.trackpadEngine.cancelActiveTouches(
            cursor: &store.cursorState,
            emitScrollCancel: emitScrollCancel
        )
        handleCancelledOutput(cancelled)
    }

    func handleCancelledOutput(_ output: TrackpadGestureOutput) {
        if let haptic = output.haptic {
            switch haptic {
            case .dragCueArmed:
                holdFeedback.impactOccurred()
            case .dragEnded:
                releaseFeedback.impactOccurred()
            }
        }
        store.dispatchCancelledTouchOutput(output, scrollSource: .trackpad)
    }
}
