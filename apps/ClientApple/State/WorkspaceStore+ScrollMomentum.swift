import CoreProtocol
import Foundation

extension WorkspaceStore {
    func cancelScrollMomentum(emitEndedIfDispatched: Bool = false) {
        let hadActiveCoast = scrollMomentumCoast != nil
            || scrollMomentumTask != nil
            || activeScrollMomentumBeganDispatched
        if !emitEndedIfDispatched || hadActiveCoast {
            scrollMomentumGeneration &+= 1
        }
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
            if !emitEndedIfDispatched {
                activeScrollBeganDispatched = false
            }
            return
        }
        let ended = InputEvent.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .momentum(.ended))
        keyboardForwarder.recordEmittedEvents([ended])
        enqueueInputEvents([ended], momentumGeneration: scrollMomentumGeneration)
    }

    func shouldSendOrdinaryInput(
        _ event: InputEvent,
        revision surfaceRevision: UInt64,
        coast momentumGeneration: UInt64?
    ) -> Bool {
        guard isEffectiveInputEnabled, isWorkspaceFocused, readyInputSurfaceRevision == surfaceRevision else {
            return false
        }
        if let momentumGeneration, momentumGeneration != scrollMomentumGeneration {
            return false
        }
        if case .scroll(_, _, _, .active(.cancelled)) = event, !activeScrollBeganDispatched {
            return false
        }
        return true
    }

    func dispatchCancelledTouchOutput(_ output: TrackpadGestureOutput) {
        var releaseEvents: [InputEvent] = []
        var ordinaryEvents: [InputEvent] = []
        for event in output.events {
            if case .pointerButton(_, isDown: false, _, _) = event {
                releaseEvents.append(event)
            } else {
                ordinaryEvents.append(event)
            }
        }
        if !releaseEvents.isEmpty {
            enqueueTrackpadOutput(
                TrackpadGestureOutput(events: releaseEvents, haptic: nil),
                allowWhileUnfocused: true
            )
        }
        if !ordinaryEvents.isEmpty {
            enqueueTrackpadOutput(TrackpadGestureOutput(events: ordinaryEvents, haptic: nil))
        }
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
        cancelScrollMomentum()
        guard isWorkspaceFocused, isEffectiveInputEnabled, connectionState.isConnected else {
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
                      self.connectionState.isConnected
                else {
                    self?.cancelScrollMomentum()
                    return
                }
                guard let event = self.stepActiveScrollMomentum(dt: 1.0 / 60.0) else {
                    return
                }
                self.keyboardForwarder.recordEmittedEvents([event])
                self.enqueueInputEvents([event], momentumGeneration: generation)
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
