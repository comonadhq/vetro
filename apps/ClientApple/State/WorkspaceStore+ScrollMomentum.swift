import CoreProtocol
import Foundation

extension WorkspaceStore {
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
        enqueueInputEvents([ended])
    }

    func shouldSendOrdinaryInput(
        _: InputEvent,
        revision surfaceRevision: UInt64,
        coast momentumGeneration: UInt64?
    ) -> Bool {
        guard isEffectiveInputEnabled, isWorkspaceFocused, readyInputSurfaceRevision == surfaceRevision else {
            return false
        }
        if let momentumGeneration, momentumGeneration != scrollMomentumGeneration {
            return false
        }
        return true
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
