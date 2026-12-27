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

    var touchIdentifiers: [ObjectIdentifier: Int] = [:]
    var landingOrigin = CGPoint.zero
    var suppressedFingerTouches: Set<ObjectIdentifier> = []
    var pinchSuppressedLocations: [ObjectIdentifier: CGPoint] = [:]
    var pendingPinchSwipePromotion = false
    var activeFingerTouchSurfaceRevision: UInt64?
    var activeContentPinchSurfaceRevision: UInt64?
    var isDragPriorityTouchSequence = false
    var contentPinchTracker = ContentZoomPinchTracker()
    private(set) lazy var pinchGestureRecognizer = UIPinchGestureRecognizer(
        target: self,
        action: #selector(handleTrackpadPinch(_:))
    )
    let dotRenderer = TrackpadDotFieldRenderer()
    var holdTimer: Timer?
    let holdFeedback = UIImpactFeedbackGenerator(style: .medium)
    let releaseFeedback = UIImpactFeedbackGenerator(style: .light)
    let lockFeedback = UIImpactFeedbackGenerator(style: .heavy)

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(DeckPalette.trackpad.color)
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
        store.showInputBlockNotice()
        let (allFingers, indirectTouches) = partitionTouches(touches)
        let fingerTouches = allFingers.filter { store.startTouch($0, on: .trackpad) == .trackpad }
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
        guard store.isWorkspaceFocused else {
            suppressFingerTouches(fingerTouches)
            return
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        if contentPinchTracker.isActive || pendingPinchSwipePromotion {
            handleFingerTouchesBeganDuringPinch(fingerTouches, timestamp: timestamp)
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
        dotRenderer.touchesBegan(samples.map { (.finger($0.id), dotPlace(of: $0)) })
        let wasDragging = store.trackpadEngine.isDragging
        let dragRevision = activeFingerTouchSurfaceRevision
        let output = store.trackpadEngine.touchesBegan(
            samples,
            at: timestamp,
            cursor: &store.cursorState
        )
        syncDragPinchPriority()
        scheduleHoldTimerIfNeeded()
        if wasDragging, !store.trackpadEngine.isDragging {
            dispatchDragReleaseOutput(output, dragRevision: dragRevision)
        } else {
            handleOutput(output)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        let (allFingers, indirectTouches) = partitionTouches(touches)
        let fingerTouches = allFingers.filter { store.owner(of: $0) == .trackpad }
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
        updatePinchSuppressedLocations(for: fingerTouches)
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
        dotRenderer.touchesMoved(samples.map { (.finger($0.id), dotPlace(of: $0)) })
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        let output = store.trackpadEngine.touchesMoved(
            samples,
            at: timestamp,
            surface: store.pointerSurface(in: bounds),
            cursor: &store.cursorState
        )
        syncDragPinchPriority()
        handleOutput(output)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        let (fingerTouches, indirectTouches) = partitionTouches(touches)
        let owned = Set(fingerTouches.filter { store.endTouch($0) == .trackpad })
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
        removePinchSuppressedLocations(for: fingerTouches)
        let unsuppressedFingers = extractUnsuppressedFingers(from: fingerTouches)
        let samples = makeSamples(from: unsuppressedFingers.filter(owned.contains))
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
        let hadTouch = fingerTouches.map { store.endTouch($0) }.contains(.trackpad)
        let sequenceRevision = activeFingerTouchSurfaceRevision
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = sequenceRevision != nil && sequenceRevision == currentOutcomeRevision
        removePinchSuppressedLocations(for: fingerTouches)
        for touch in fingerTouches {
            suppressedFingerTouches.remove(ObjectIdentifier(touch))
        }
        let dotIDs = dotTouchIDs(for: fingerTouches)
        removeIdentifiers(for: fingerTouches)
        dotRenderer.touchesEnded(dotIDs)
        guard hadTouch else {
            return
        }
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
        if window == nil {
            store.surfaceWentAway(.trackpad)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let previewPoint = previewTouch.map { CGPoint(x: bounds.width * $0.x, y: bounds.height * $0.y) }
        dotRenderer.updateLayout(bounds: bounds, previewPoint: previewPoint)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinchGestureRecognizer,
           shouldBlockPinch(touchCount: pinchGestureRecognizer.numberOfTouches) {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

extension TrackpadControlUIView: UIGestureRecognizerDelegate {}

extension TrackpadControlUIView {
    var hasDragPinchPriority: Bool {
        isDragPriorityTouchSequence || store.trackpadEngine.isHoldCueArmed || store.trackpadEngine.isDragging
    }

    func shouldBlockPinch(touchCount: Int) -> Bool {
        (touchCount > 0 && (store.drawsWithPencil || store.hasTouch(of: .simulatorFingers)))
            || hasDragPinchPriority
            || touchCount > 2
            || touchIdentifiers.count >= 3
            || store.trackpadEngine.blocksPinch
    }

    func syncDragPinchPriority() {
        if store.trackpadEngine.isHoldCueArmed || store.trackpadEngine.isDragging {
            isDragPriorityTouchSequence = true
        }
    }
}
