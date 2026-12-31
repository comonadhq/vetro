import CoreProtocol
import Foundation

enum ScrollInputSource: Hashable, Sendable {
    case trackpad
    case directPicture
}

enum ScrollDispatchTag: Equatable, Sendable {
    case none
    case activeSource(ScrollInputSource)
    case momentumCoast(UInt64)
    case interruptedMomentumEnd(blockedGeneration: UInt64)

    var activeSource: ScrollInputSource? {
        if case let .activeSource(source) = self {
            return source
        }
        return nil
    }
}

extension WorkspaceStore {
    func resetScrollTrackingForBlockedInput() {
        scrollBlockedInputGeneration &+= 1
        cancelScrollMomentum()
        activeScrollBeganSources.removeAll()
    }

    var endOfPictureScroll: [InputEvent] {
        activeScrollBeganSources.contains(.directPicture)
            ? [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled))] : []
    }

    func recordDispatchedScrollPhase(_ phase: ScrollGesturePhase, source: ScrollInputSource?) {
        switch phase {
        case .active(.began):
            if let source {
                activeScrollBeganSources.insert(source)
            }
        case .active(.ended), .active(.cancelled):
            if let source {
                activeScrollBeganSources.remove(source)
            }
        case .momentum(.began):
            activeScrollMomentumBeganDispatched = true
        case .momentum(.ended):
            activeScrollMomentumBeganDispatched = false
        case .none, .active(.changed), .active(.mayBegin), .momentum(.changed):
            break
        }
    }

    func cancelScrollMomentum(emitEndedIfDispatched: Bool = false) {
        scrollMomentumGeneration &+= 1
        scrollMomentumTask?.cancel()
        scrollMomentumTask = nil
        scrollMomentumCoast = nil
        let hadDispatchedBegin = activeScrollMomentumBeganDispatched
        activeScrollMomentumBeganDispatched = false
        guard emitEndedIfDispatched,
              hadDispatchedBegin,
              isWorkspaceFocused,
              isEffectiveInputEnabled,
              connectionState.isConnected
        else {
            return
        }
        let ended = InputEvent.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .momentum(.ended))
        keyboardForwarder.recordEmittedEvents([ended])
        enqueueInputEvents(
            [ended],
            scrollTag: .interruptedMomentumEnd(blockedGeneration: scrollBlockedInputGeneration)
        )
    }

    func shouldSendOrdinaryInput(
        _ event: InputEvent,
        revision surfaceRevision: UInt64,
        scrollTag: ScrollDispatchTag
    ) -> Bool {
        guard isEffectiveInputEnabled, isWorkspaceFocused, readyInputSurfaceRevision == surfaceRevision else {
            return false
        }
        switch scrollTag {
        case .none:
            return true
        case let .activeSource(source):
            if case .scroll(_, _, _, .active(.cancelled)) = event {
                return activeScrollBeganSources.contains(source)
            }
            return true
        case let .momentumCoast(generation):
            return generation == scrollMomentumGeneration
        case let .interruptedMomentumEnd(blockedGeneration):
            return blockedGeneration == scrollBlockedInputGeneration
        }
    }

    func dispatchCancelledTouchOutput(
        _ output: TrackpadGestureOutput,
        scrollSource: ScrollInputSource = .trackpad
    ) {
        var releaseEvents: [InputEvent] = []
        var ordinaryEvents: [InputEvent] = []
        for event in output.events {
            if event.isRelease {
                releaseEvents.append(event)
            } else {
                ordinaryEvents.append(event)
            }
        }
        if !releaseEvents.isEmpty {
            enqueueTrackpadOutput(
                TrackpadGestureOutput(events: releaseEvents, haptic: nil),
                allowWhileUnfocused: true,
                scrollSource: scrollSource
            )
        }
        if !ordinaryEvents.isEmpty {
            enqueueTrackpadOutput(
                TrackpadGestureOutput(events: ordinaryEvents, haptic: nil),
                scrollSource: scrollSource
            )
        }
    }

    func resetDispatchedInputTracking() {
        forgetHeldInputs()
        endHoldSign()
        lastDispatchedPointerPosition = nil
    }

    func resolvedReleaseFrame(for event: InputEvent, surfaceRevision: UInt64) -> WireFrame? {
        let release = resolvedRelease(of: event, surfaceRevision: surfaceRevision)
        guard let payload = try? SurfaceInput(surfaceRevision: surfaceRevision, event: release).encode() else {
            return nil
        }
        return try? WireFrame(channel: .input, payload: payload)
    }

    func resolvedRelease(of event: InputEvent, surfaceRevision: UInt64) -> InputEvent {
        let resolvedEvent: InputEvent
        let canUseEventPosition = isEffectiveInputEnabled
            && isWorkspaceFocused
            && readyInputSurfaceRevision == surfaceRevision
        if case let .pointerButton(button, false, _, _) = event,
           !canUseEventPosition,
           let safePosition = lastDispatchedPointerPosition {
            resolvedEvent = .pointerButton(
                button: button,
                isDown: false,
                normalizedX: safePosition.x,
                normalizedY: safePosition.y
            )
        } else {
            resolvedEvent = event
        }
        switch resolvedEvent {
        case let .pointerButton(_, _, normalizedX, normalizedY),
             let .pointerMove(normalizedX, normalizedY):
            lastDispatchedPointerPosition = (normalizedX, normalizedY)
        case .key, .scroll, .dictatedText, .typedText, .systemAction, .contentZoom, .device:
            break
        }
        return resolvedEvent
    }

    func enqueueButtonReleases(_ events: [InputEvent], preferredSurfaceRevision: UInt64?) {
        guard !events.isEmpty else {
            return
        }
        keyboardForwarder.recordEmittedEvents(events)
        enqueueInputEvents(
            events,
            allowWhileViewOnly: true,
            allowWhileUnfocused: true,
            preferredSurfaceRevision: preferredSurfaceRevision ?? readyInputSurfaceRevision
        )
    }

    func startScrollMomentum(_ coast: ScrollMomentumCoast, frameInterval: Duration = .milliseconds(16)) {
        cancelScrollMomentum(emitEndedIfDispatched: true)
        guard isWorkspaceFocused,
              isEffectiveInputEnabled,
              connectionState.isConnected,
              let surfaceRevision = readyInputSurfaceRevision
        else {
            return
        }
        let generation = scrollMomentumGeneration
        scrollMomentumCoast = coast
        scrollMomentumTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.scrollMomentumGeneration == generation,
                      self.isWorkspaceFocused,
                      self.isEffectiveInputEnabled,
                      self.connectionState.isConnected,
                      self.readyInputSurfaceRevision == surfaceRevision
                else {
                    self?.cancelScrollMomentum()
                    return
                }
                guard let event = self.stepActiveScrollMomentum(dt: 1.0 / 60.0) else {
                    return
                }
                self.keyboardForwarder.recordEmittedEvents([event])
                self.enqueueInputEvents([event], scrollTag: .momentumCoast(generation))
                if self.scrollMomentumCoast == nil {
                    return
                }
                try? await Task.sleep(for: frameInterval)
            }
        }
    }

    @discardableResult
    func stepActiveScrollMomentum(dt: TimeInterval) -> InputEvent? {
        guard isWorkspaceFocused, isEffectiveInputEnabled, connectionState.isConnected else {
            cancelScrollMomentum()
            return nil
        }
        guard var coast = scrollMomentumCoast else {
            return nil
        }
        pictureTouch.noteCoast(velocityX: coast.velocityX, velocityY: coast.velocityY, at: pictureTouch.now())
        guard let event = coast.stepMomentum(dt: dt) else {
            cancelScrollMomentum()
            return nil
        }
        if coast.isFinished {
            scrollMomentumTask?.cancel()
            scrollMomentumTask = nil
            scrollMomentumCoast = nil
        } else {
            scrollMomentumCoast = coast
        }
        return event
    }
}
