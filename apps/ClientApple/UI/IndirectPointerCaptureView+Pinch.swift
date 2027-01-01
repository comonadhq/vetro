import CoreProtocol
import UIKit

extension IndirectPointerCaptureUIView {
    @objc func handleScreenPinch(_ recognizer: UIPinchGestureRecognizer) {
        handlePinch(
            state: recognizer.state,
            scale: recognizer.scale,
            location: recognizer.location(in: self),
            touchCount: recognizer.numberOfTouches
        )
    }

    private var canZoomPicture: Bool {
        store.isSceneActive
            && !store.isModalPresented
            && !store.faceIDLockController.shouldBlockVideoFrames
            && !store.isPencilInUse
    }

    func handlePinch(
        state: UIGestureRecognizer.State,
        scale: CGFloat,
        location: CGPoint,
        touchCount: Int
    ) {
        let canZoom = canZoomPicture
        switch state {
        case .began:
            beginPinch(at: location, touchCount: touchCount, canZoom: canZoom)
        case .changed:
            if touchCount > 2 || directTouchIdentifiers.count >= 3 {
                cancelLocalPinchForSwipePromotion(preserveForPromotion: !pinchSuppressedLocations.isEmpty)
                return
            }
            guard canZoom,
                  case var .active(active) = pinchPhase
            else {
                abandonPinch()
                return
            }
            let hasMultiTouch = active.hasMultiTouchContacts || touchCount >= 2
            let effectiveLocation = (touchCount >= 2 || (!hasMultiTouch && touchCount == 0))
                ? location
                : active.lastValidLocation
            active.lastValidLocation = effectiveLocation
            active.hasMultiTouchContacts = hasMultiTouch
            pinchPhase = .active(active)
            applyPinchZoom(
                startScale: active.startScale,
                gestureScale: scale,
                anchorHostPoint: active.anchorHostPoint,
                location: effectiveLocation,
                settle: false
            )
            if !hasMultiTouch {
                store.cursorState.keepMouse(under: location, videoSize: store.videoRenderer.videoSize, in: bounds.size)
            }
        case .ended:
            if canZoom,
               case let .active(active) = pinchPhase {
                applyPinchZoom(
                    startScale: active.startScale,
                    gestureScale: scale,
                    anchorHostPoint: active.anchorHostPoint,
                    location: touchCount >= 2 ? location : active.lastValidLocation,
                    settle: true
                )
                if !active.hasMultiTouchContacts {
                    store.cursorState.keepMouse(
                        under: location,
                        videoSize: store.videoRenderer.videoSize,
                        in: bounds.size
                    )
                }
                store.cursorState.settleZoom()
                store.notePictureZoom()
            }
            pinchPhase = .idle
            clearPinchPromotionState()
        case .cancelled, .failed, .possible:
            abandonPinch()
        @unknown default:
            abandonPinch()
        }
    }

    private func abandonPinch() {
        if case .active = pinchPhase {
            store.cursorState.settleZoom()
        }
        pinchPhase = .idle
        clearPinchPromotionState()
    }

    func shouldBlockPinch(touchCount: Int) -> Bool {
        if store.drawsWithPencil {
            return store.isPencilInUse || store.trackpadEngine.blocksPinch
        }
        if touchCount > 2 || directTouchIdentifiers.count >= 3 || (touchCount > 0 && store.usesSimulatorFingers) {
            return true
        }
        if isRelativeTrackpadModeActive {
            return hasRelativeDragPinchPriority || store.trackpadEngine.blocksPinch
        }
        return store.pictureTouchEngine.blocksPinch
    }

    func beginPinch(at location: CGPoint, touchCount: Int, canZoom: Bool) {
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
        store.pinchStarts()
        let retainedLocations = captureActiveDirectLocations(isRelativeTrackpad: isRelativeTrackpadModeActive)
        if isRelativeTrackpadModeActive {
            suppressAndCancelRelativeTrackpadTouches(emitScrollCancel: true)
        } else {
            suppressAndCancelDirectPictureTouches()
        }
        pinchSuppressedLocations = retainedLocations
        pendingPinchSwipePromotion = false
        activePinchSurfaceRevision = store.readyInputSurfaceRevision
        let anchorHostPoint = store.cursorState.normalizedPoint(
            for: location,
            in: bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        pinchPhase = .active(
            ActivePinchState(
                startScale: store.cursorState.zoomScale,
                startViewportOffset: store.cursorState.viewportOffset,
                anchorHostPoint: anchorHostPoint,
                lastValidLocation: location,
                hasMultiTouchContacts: touchCount >= 2
            )
        )
    }

    func applyPinchZoom(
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

    func captureActiveDirectLocations(isRelativeTrackpad: Bool) -> [ObjectIdentifier: CGPoint] {
        let activeMap = isRelativeTrackpad
            ? store.trackpadEngine.activeTouches
            : store.pictureTouchEngine.activeTouches
        return directTouchIdentifiers.reduce(into: [:]) { result, entry in
            if let point = activeMap[entry.value] {
                result[entry.key] = point
            }
        }
    }

    func clearPinchPromotionState() {
        pinchSuppressedLocations.removeAll()
        pendingPinchSwipePromotion = false
        activePinchSurfaceRevision = nil
    }

    func updatePinchSuppressedDirectLocations(for touches: [UITouch]) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            if pinchSuppressedLocations[key] != nil {
                pinchSuppressedLocations[key] = touch.location(in: self)
            }
        }
    }

    func removePinchSuppressedDirectLocations(for touches: [UITouch]) {
        for touch in touches {
            pinchSuppressedLocations.removeValue(forKey: ObjectIdentifier(touch))
        }
        if pinchSuppressedLocations.isEmpty {
            pendingPinchSwipePromotion = false
            if pinchPhase == .idle {
                activePinchSurfaceRevision = nil
            }
        }
    }

    func cancelLocalPinchForSwipePromotion(preserveForPromotion: Bool) {
        if case let .active(active) = pinchPhase {
            store.cursorState.restoreZoomViewport(
                scale: active.startScale,
                viewportOffset: active.startViewportOffset
            )
        }
        pinchPhase = .idle
        if pinchGestureRecognizer.state == .began || pinchGestureRecognizer.state == .changed {
            pinchGestureRecognizer.isEnabled = false
            pinchGestureRecognizer.isEnabled = true
        }
        if preserveForPromotion {
            pendingPinchSwipePromotion = true
        } else {
            clearPinchPromotionState()
        }
    }

    func handleDirectTouchesBeganDuringPinch(
        _ directTouches: [UITouch],
        timestamp: TimeInterval,
        isRelativeTrackpad: Bool
    ) {
        let incomingKeys = Set(directTouches.map(ObjectIdentifier.init))
        let combinedCount = Set(pinchSuppressedLocations.keys).union(incomingKeys).count
        guard combinedCount >= 3 else {
            suppressDirectTouches(directTouches)
            for touch in directTouches {
                pinchSuppressedLocations[ObjectIdentifier(touch)] = touch.location(in: self)
            }
            return
        }
        let pinchRevision = activePinchSurfaceRevision
        let retained = pinchSuppressedLocations
        cancelLocalPinchForSwipePromotion(preserveForPromotion: false)
        guard store.isWorkspaceFocused,
              store.isEffectiveInputEnabled,
              let readyRevision = store.readyInputSurfaceRevision,
              pinchRevision == nil || pinchRevision == readyRevision
        else {
            suppressDirectTouches(directTouches)
            return
        }
        activeDirectTouchSurfaceRevision = readyRevision
        var samples: [TrackpadTouchSample] = []
        for (key, point) in retained where !incomingKeys.contains(key) {
            suppressedDirectTouches.remove(key)
            let identifier = store.makeTouchID()
            directTouchIdentifiers[key] = identifier
            samples.append(TrackpadTouchSample(id: identifier, location: point))
        }
        for touch in directTouches {
            suppressedDirectTouches.remove(ObjectIdentifier(touch))
        }
        samples.append(contentsOf: makeDirectSamples(from: directTouches))
        if isRelativeTrackpad {
            let output = store.trackpadEngine.touchesBegan(
                samples,
                at: timestamp,
                cursor: &store.cursorState
            )
            syncRelativeDragPinchPriority()
            scheduleRelativeHoldTimerIfNeeded()
            dispatchRelativeTrackpadOutput(output)
        } else {
            let output = store.pictureTouchEngine.touchesBegan(
                samples,
                at: timestamp,
                containerSize: bounds.size,
                cursor: &store.cursorState
            )
            store.enqueueTrackpadOutput(output, scrollSource: .directPicture)
        }
    }
}
