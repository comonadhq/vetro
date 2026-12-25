import CoreProtocol
import UIKit

extension TrackpadControlUIView {
    func installIndirectPointerGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleIndirectHover(_:)))
        hover.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        addGestureRecognizer(hover)
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.allowedTouchTypes = []
        addGestureRecognizer(scrollPan)
        pinchGestureRecognizer.cancelsTouchesInView = false
        pinchGestureRecognizer.delegate = self
        addGestureRecognizer(pinchGestureRecognizer)
        addGestureRecognizer(ThumbRestRecognizer(surface: .trackpad) { [weak self] in self?.store })
    }

    @objc func handleTrackpadPinch(_ recognizer: UIPinchGestureRecognizer) {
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
            store.pinchStarts()
            let retainedLocations = captureActiveFingerLocations()
            activeContentPinchSurfaceRevision = readyRevision
            suppressActiveFingers(emitScrollCancel: true)
            pinchSuppressedLocations = retainedLocations
            pendingPinchSwipePromotion = false
        } else {
            let pinchRevision = activeContentPinchSurfaceRevision
            if state == .ended || state == .cancelled || state == .failed {
                activeContentPinchSurfaceRevision = nil
                pinchSuppressedLocations.removeAll()
                pendingPinchSwipePromotion = false
            }
            guard let pinchRevision, pinchRevision == currentOutcomeRevision else {
                resetContentPinch()
                return
            }
            if state == .changed, touchCount > 2 || touchIdentifiers.count >= 3 {
                let retained = pinchSuppressedLocations
                cancelContentPinchForSwipePromotion(preserveRevisionForPromotion: !retained.isEmpty, scale: scale)
                pinchSuppressedLocations = retained
                pendingPinchSwipePromotion = !retained.isEmpty
                return
            }
        }
        let events = contentPinchTracker.handlePinch(state: state, scale: scale)
        guard !events.isEmpty else {
            return
        }
        store.enqueueTrackpadOutput(TrackpadGestureOutput(events: events, haptic: nil))
    }

    @objc func handleIndirectHover(_ recognizer: UIHoverGestureRecognizer) {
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

    @objc func handleIndirectScroll(_ recognizer: UIPanGestureRecognizer) {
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

    func scheduleHoldTimerIfNeeded() {
        holdTimer?.invalidate()
        guard touchIdentifiers.count == 1, store.isEffectiveInputEnabled, store.blockOfThePointer == nil,
              let wait = store.trackpadEngine.nextHoldStageSeconds
        else {
            holdTimer = nil
            return
        }
        holdFeedback.prepare()
        holdTimer = Timer.scheduledTimer(
            withTimeInterval: wait,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                self?.holdTimerFired()
            }
        }
    }

    func holdTimerFired() {
        guard store.blockOfThePointer == nil else {
            return
        }
        let output = store.trackpadEngine.evaluateHoldTimer(at: CACurrentMediaTime(), cursor: &store.cursorState)
        syncDragPinchPriority()
        handleOutput(output)
        scheduleHoldTimerIfNeeded()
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
            case .dragLocked:
                lockFeedback.impactOccurred()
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

    func dispatchDragReleaseOutput(_ output: TrackpadGestureOutput, dragRevision: UInt64?) {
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

    func partitionTouches(_ touches: Set<UITouch>) -> (finger: [UITouch], indirect: [UITouch]) {
        var finger: [UITouch] = []
        var indirect: [UITouch] = []
        for touch in touches where !isIgnoredPalm(touch) {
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

    private var windowOrigin: CGPoint {
        convert(CGPoint.zero, to: nil)
    }

    func dotPlace(of sample: TrackpadTouchSample) -> CGPoint {
        let origin = windowOrigin
        return CGPoint(
            x: sample.location.x + landingOrigin.x - origin.x,
            y: sample.location.y + landingOrigin.y - origin.y
        )
    }

    private func isIgnoredPalm(_ touch: UITouch) -> Bool {
        let key = ObjectIdentifier(touch)
        return touch.type == .direct && store.drawsWithPencil && touchIdentifiers[key] == nil
            && !suppressedFingerTouches.contains(key)
    }

    func makeSamples(from touches: [UITouch]) -> [TrackpadTouchSample] {
        if touchIdentifiers.isEmpty {
            landingOrigin = windowOrigin
        }
        return touches.map { touch in
            let key = ObjectIdentifier(touch)
            let identifier: Int
            if let existing = touchIdentifiers[key] {
                identifier = existing
            } else {
                identifier = store.makeTouchID()
                touchIdentifiers[key] = identifier
            }
            let place = touch.location(in: nil)
            return TrackpadTouchSample(
                id: identifier,
                location: CGPoint(x: place.x - landingOrigin.x, y: place.y - landingOrigin.y)
            )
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
        pinchSuppressedLocations.removeAll()
        pendingPinchSwipePromotion = false
        contentPinchTracker.reset()
        dotRenderer.endPinchTouches()
    }

    func captureActiveFingerLocations() -> [ObjectIdentifier: CGPoint] {
        touchIdentifiers.reduce(into: [:]) { result, entry in
            if let point = store.trackpadEngine.activeTouches[entry.value] {
                result[entry.key] = point
            }
        }
    }

    func updatePinchSuppressedLocations(for touches: [UITouch]) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            if pinchSuppressedLocations[key] != nil {
                pinchSuppressedLocations[key] = touch.location(in: self)
            }
        }
    }

    func removePinchSuppressedLocations(for touches: [UITouch]) {
        for touch in touches {
            pinchSuppressedLocations.removeValue(forKey: ObjectIdentifier(touch))
        }
        if pinchSuppressedLocations.isEmpty {
            pendingPinchSwipePromotion = false
            if !contentPinchTracker.isActive {
                activeContentPinchSurfaceRevision = nil
            }
        }
    }

    func cancelContentPinchForSwipePromotion(preserveRevisionForPromotion: Bool, scale: CGFloat = 1.0) {
        if contentPinchTracker.isActive {
            let cancelled = contentPinchTracker.handlePinch(state: .cancelled, scale: scale)
            if !cancelled.isEmpty {
                store.enqueueTrackpadOutput(TrackpadGestureOutput(events: cancelled, haptic: nil))
            }
        }
        if !preserveRevisionForPromotion {
            activeContentPinchSurfaceRevision = nil
        }
        dotRenderer.endPinchTouches()
        if pinchGestureRecognizer.state == .began || pinchGestureRecognizer.state == .changed {
            pinchGestureRecognizer.isEnabled = false
            pinchGestureRecognizer.isEnabled = true
        }
    }

    func handleFingerTouchesBeganDuringPinch(_ fingerTouches: [UITouch], timestamp: TimeInterval) {
        let incomingKeys = Set(fingerTouches.map(ObjectIdentifier.init))
        let combinedCount = Set(pinchSuppressedLocations.keys).union(incomingKeys).count
        guard combinedCount >= 3 else {
            suppressFingerTouches(fingerTouches)
            for touch in fingerTouches {
                pinchSuppressedLocations[ObjectIdentifier(touch)] = touch.location(in: self)
            }
            return
        }
        let pinchRevision = activeContentPinchSurfaceRevision
        let currentOutcomeRevision = store.displayFocusState.activeOutcome?.surfaceRevision
        cancelContentPinchForSwipePromotion(preserveRevisionForPromotion: false)
        let retained = pinchSuppressedLocations
        pinchSuppressedLocations.removeAll()
        pendingPinchSwipePromotion = false
        guard store.isEffectiveInputEnabled,
              let readyRevision = store.readyInputSurfaceRevision,
              pinchRevision == nil || pinchRevision == currentOutcomeRevision
        else {
            suppressFingerTouches(fingerTouches)
            return
        }
        activeFingerTouchSurfaceRevision = readyRevision
        var samples: [TrackpadTouchSample] = []
        for (key, point) in retained where !incomingKeys.contains(key) {
            suppressedFingerTouches.remove(key)
            let identifier = store.makeTouchID()
            touchIdentifiers[key] = identifier
            samples.append(TrackpadTouchSample(id: identifier, location: point))
        }
        for touch in fingerTouches {
            suppressedFingerTouches.remove(ObjectIdentifier(touch))
        }
        samples.append(contentsOf: makeSamples(from: fingerTouches))
        dotRenderer.touchesBegan(samples.map { (.finger($0.id), $0.location) })
        let output = store.trackpadEngine.touchesBegan(
            samples,
            at: timestamp,
            cursor: &store.cursorState
        )
        syncDragPinchPriority()
        scheduleHoldTimerIfNeeded()
        handleOutput(output)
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
        pinchSuppressedLocations.removeAll()
        pendingPinchSwipePromotion = false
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
            case .dragLocked:
                lockFeedback.impactOccurred()
            case .dragEnded:
                releaseFeedback.impactOccurred()
            }
        }
        store.dispatchCancelledTouchOutput(output, scrollSource: .trackpad)
    }
}
