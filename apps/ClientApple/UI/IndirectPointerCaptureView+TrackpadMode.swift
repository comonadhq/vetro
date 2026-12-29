import CoreProtocol
import SwiftUI
import UIKit

struct IndirectPointerCaptureView: UIViewRepresentable {
    let store: WorkspaceStore
    var hostName: String = ""
    var isRelativeTrackpadModeActive = false
    var isInputEnabled = true
    var hasRenderedFrame = false
    var isPrivacyLocked = false
    var showsOwnArrow = false
    var mode: VetroFunction?
    var coveredByControls = false

    func makeUIView(context _: Context) -> IndirectPointerCaptureUIView {
        let view = IndirectPointerCaptureUIView(
            store: store,
            isRelativeTrackpadModeActive: isRelativeTrackpadModeActive,
            hostName: hostName
        )
        view.showsOwnArrow = showsOwnArrow
        view.mode = mode
        view.syncAccessibility(
            hostName: hostName,
            isInputEnabled: isInputEnabled,
            hasRenderedFrame: hasRenderedFrame,
            isPrivacyLocked: isPrivacyLocked,
            covered: coveredByControls
        )
        return view
    }

    func updateUIView(_ uiView: IndirectPointerCaptureUIView, context _: Context) {
        uiView.store = store
        uiView.isRelativeTrackpadModeActive = isRelativeTrackpadModeActive
        uiView.showsOwnArrow = showsOwnArrow
        uiView.mode = mode
        uiView.syncAccessibility(
            hostName: hostName,
            isInputEnabled: isInputEnabled,
            hasRenderedFrame: hasRenderedFrame,
            isPrivacyLocked: isPrivacyLocked,
            covered: coveredByControls
        )
    }
}

extension IndirectPointerCaptureUIView {
    func suppressAndCancelDirectPictureTouches(emitScrollCancel: Bool = true) {
        store.cancelScrollMomentum(emitEndedIfDispatched: true)
        for key in directTouchIdentifiers.keys {
            suppressedDirectTouches.insert(key)
        }
        directTouchIdentifiers.removeAll()
        clearPinchPromotionState()
        activeDirectTouchSurfaceRevision = nil
        activeDragSurfaceRevision = nil
        let output = store.pictureTouchEngine.cancelActiveTouches(
            cursor: &store.cursorState,
            emitScrollCancel: emitScrollCancel
        )
        store.dispatchCancelledTouchOutput(output, scrollSource: .directPicture)
    }

    func makeTouchStart(for touches: [UITouch], at timestamp: TimeInterval) -> TouchStart {
        guard store.pictureTouchEngine.mode == .idle, let first = touches.first else {
            return .classic
        }
        return store.startPictureTouch(
            at: first.location(in: self),
            isPencil: first.type == .pencil,
            in: bounds.size,
            time: timestamp
        )
    }

    func suppressDirectTouches(_ touches: [UITouch]) {
        for touch in touches {
            suppressedDirectTouches.insert(ObjectIdentifier(touch))
        }
    }

    func extractUnsuppressedDirectTouches(from touches: [UITouch]) -> [UITouch] {
        var unsuppressed: [UITouch] = []
        for touch in touches {
            let key = ObjectIdentifier(touch)
            if suppressedDirectTouches.remove(key) == nil, directTouchIdentifiers[key] != nil {
                unsuppressed.append(touch)
            }
        }
        return unsuppressed
    }

    func makeDirectSamples(from touches: [UITouch]) -> [TrackpadTouchSample] {
        followTheOrigin()
        return touches.map { touch in
            let key = ObjectIdentifier(touch)
            let identifier: Int
            if let existing = directTouchIdentifiers[key] {
                identifier = existing
            } else {
                identifier = store.makeTouchID()
                directTouchIdentifiers[key] = identifier
            }
            return TrackpadTouchSample(id: identifier, location: touch.location(in: self))
        }
    }

    func removeDirectIdentifiers(for touches: [UITouch]) {
        for touch in touches {
            directTouchIdentifiers.removeValue(forKey: ObjectIdentifier(touch))
        }
        if directTouchIdentifiers.isEmpty {
            if suppressedDirectTouches.isEmpty, !store.isPictureTouched {
                store.pictureTouchEnded()
            }
            isDragPriorityTouchSequence = false
            activeDirectTouchSurfaceRevision = nil
        }
    }

    var hasRelativeDragPinchPriority: Bool {
        isDragPriorityTouchSequence || store.trackpadEngine.isHoldCueArmed || store.trackpadEngine.isDragging
    }

    func evaluateRelativeHoldTimer(at timestamp: TimeInterval) {
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = activeDirectTouchSurfaceRevision != nil
            && activeDirectTouchSurfaceRevision == currentOutcomeRevision
        guard isRelativeTrackpadModeActive,
              pinchPhase == .idle,
              store.isWorkspaceFocused,
              store.isEffectiveInputEnabled,
              store.blockOfThePointer == nil,
              surfaceMatches
        else {
            return
        }
        let output = store.trackpadEngine.evaluateHoldTimer(at: timestamp, cursor: &store.cursorState)
        syncRelativeDragPinchPriority()
        dispatchRelativeTrackpadOutput(output)
        scheduleRelativeHoldTimerIfNeeded()
    }

    func cancelActiveDirectTouchesForModeSwitch(wasRelativeTrackpad: Bool) {
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        let surfaceMatches = activeDirectTouchSurfaceRevision != nil
            && activeDirectTouchSurfaceRevision == currentOutcomeRevision
        if wasRelativeTrackpad {
            suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: surfaceMatches)
        } else {
            suppressAndCancelDirectPictureTouches(emitScrollCancel: surfaceMatches)
        }
    }

    func handleRelativeTrackpadTouchesBegan(_ directTouches: [UITouch], timestamp: TimeInterval) {
        guard !directTouches.isEmpty else {
            return
        }
        store.cancelScrollMomentum(emitEndedIfDispatched: true)
        if pinchPhase != .idle || pendingPinchSwipePromotion {
            handleDirectTouchesBeganDuringPinch(directTouches, timestamp: timestamp, isRelativeTrackpad: true)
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
            suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: false)
            return
        }
        let wasDragging = store.trackpadEngine.isDragging
        let dragRevision = activeDragSurfaceRevision
        let samples = makeDirectSamples(from: directTouches)
        let output = store.trackpadEngine.touchesBegan(
            samples,
            at: timestamp,
            cursor: &store.cursorState
        )
        if wasDragging, !store.trackpadEngine.isDragging {
            activeDragSurfaceRevision = nil
        }
        syncRelativeDragPinchPriority()
        scheduleRelativeHoldTimerIfNeeded()
        if wasDragging, !store.trackpadEngine.isDragging {
            dispatchRelativeTrackpadEndOutput(output, wasDragging: true, dragRevision: dragRevision)
        } else {
            dispatchRelativeTrackpadOutput(output)
        }
    }

    func handleRelativeTrackpadTouchesMoved(_ directTouches: [UITouch], timestamp: TimeInterval) {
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
            suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: surfaceMatches)
            return
        }
        let wasDragging = store.trackpadEngine.isDragging
        let samples = makeDirectSamples(from: activeDirect)
        let output = store.trackpadEngine.touchesMoved(
            samples,
            at: timestamp,
            surface: store.pointerSurface(in: bounds),
            cursor: &store.cursorState
        )
        if !wasDragging, store.trackpadEngine.isDragging {
            activeDragSurfaceRevision = activeDirectTouchSurfaceRevision ?? store.readyInputSurfaceRevision
        }
        syncRelativeDragPinchPriority()
        dispatchRelativeTrackpadOutput(output)
    }

    func handleRelativeTrackpadTouchesEnded(_ directTouches: [UITouch], timestamp: TimeInterval) {
        guard !directTouches.isEmpty else {
            return
        }
        let sequenceRevision = activeDirectTouchSurfaceRevision
        removePinchSuppressedDirectLocations(for: directTouches)
        let unsuppressed = extractUnsuppressedDirectTouches(from: directTouches)
        let samples = makeDirectSamples(from: unsuppressed)
        removeDirectIdentifiers(for: directTouches)
        cancelRelativeHoldTimerIfIdle()
        guard !samples.isEmpty else {
            return
        }
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        guard let sequenceRevision, sequenceRevision == currentOutcomeRevision else {
            suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: false)
            return
        }
        let wasDragging = store.trackpadEngine.isDragging
        let dragRevision = activeDragSurfaceRevision
        let output = store.trackpadEngine.touchesEnded(
            samples,
            at: timestamp,
            cursor: &store.cursorState
        )
        if !store.trackpadEngine.isDragging {
            activeDragSurfaceRevision = nil
        }
        dispatchRelativeTrackpadEndOutput(output, wasDragging: wasDragging, dragRevision: dragRevision)
    }

    func handleRelativeTrackpadTouchesCancelled(_ directTouches: [UITouch]) {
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
        invalidateRelativeHoldTimer()
        let output = store.trackpadEngine.cancelActiveTouches(
            cursor: &store.cursorState,
            emitScrollCancel: surfaceMatches
        )
        triggerRelativeHaptic(output.haptic)
        store.dispatchCancelledTouchOutput(output, scrollSource: .trackpad)
    }

    func suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: Bool) {
        store.cancelScrollMomentum(emitEndedIfDispatched: true)
        for key in directTouchIdentifiers.keys {
            suppressedDirectTouches.insert(key)
        }
        directTouchIdentifiers.removeAll()
        clearPinchPromotionState()
        isDragPriorityTouchSequence = false
        activeDirectTouchSurfaceRevision = nil
        activeDragSurfaceRevision = nil
        invalidateRelativeHoldTimer()
        let output = store.trackpadEngine.cancelActiveTouches(
            cursor: &store.cursorState,
            emitScrollCancel: emitScrollCancel
        )
        triggerRelativeHaptic(output.haptic)
        store.dispatchCancelledTouchOutput(output, scrollSource: .trackpad)
    }

    func invalidateRelativeHoldTimer() {
        relativeHoldTimer?.invalidate()
        relativeHoldTimer = nil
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

extension IndirectPointerCaptureUIView {
    func syncRelativeDragPinchPriority() {
        if store.trackpadEngine.isHoldCueArmed || store.trackpadEngine.isDragging {
            isDragPriorityTouchSequence = true
        }
    }

    func scheduleRelativeHoldTimerIfNeeded() {
        invalidateRelativeHoldTimer()
        guard directTouchIdentifiers.count == 1, store.blockOfThePointer == nil,
              let wait = store.trackpadEngine.nextHoldStageSeconds
        else {
            return
        }
        relativeHoldFeedback.prepare()
        relativeHoldTimer = Timer.scheduledTimer(
            withTimeInterval: wait,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateRelativeHoldTimer(at: CACurrentMediaTime())
            }
        }
    }

    func cancelRelativeHoldTimerIfIdle() {
        if directTouchIdentifiers.isEmpty {
            invalidateRelativeHoldTimer()
        }
    }

    func triggerRelativeHaptic(_ haptic: TrackpadHapticCue?) {
        guard let haptic else {
            return
        }
        switch haptic {
        case .dragCueArmed:
            relativeHoldFeedback.impactOccurred()
        case .dragLocked:
            relativeLockFeedback.impactOccurred()
        case .dragEnded:
            relativeReleaseFeedback.impactOccurred()
        }
    }

    func dispatchRelativeTrackpadOutput(_ output: TrackpadGestureOutput) {
        triggerRelativeHaptic(output.haptic)
        guard !output.events.isEmpty || output.momentumCoast != nil else {
            return
        }
        store.enqueueTrackpadOutput(output, scrollSource: .trackpad)
    }

    func dispatchRelativeTrackpadEndOutput(
        _ output: TrackpadGestureOutput,
        wasDragging: Bool,
        dragRevision: UInt64?
    ) {
        triggerRelativeHaptic(output.haptic)
        guard wasDragging else {
            store.enqueueTrackpadOutput(output, scrollSource: .trackpad)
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
                scrollSource: .trackpad
            )
        }
        store.enqueueButtonReleases(releaseEvents, preferredSurfaceRevision: dragRevision)
    }
}
