import CoreProtocol
import Foundation

extension WorkspaceStore {
    func cancelScrollMomentum() {
        scrollMomentumTask?.cancel()
        scrollMomentumTask = nil
        scrollMomentumCoast = nil
    }

    func startScrollMomentum(_ coast: ScrollMomentumCoast, frameInterval: Duration = .milliseconds(16)) {
        cancelScrollMomentum()
        guard isWorkspaceFocused, isEffectiveInputEnabled, connectionState.isConnected else {
            return
        }
        scrollMomentumCoast = coast
        scrollMomentumTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self,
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
                self.enqueueInputEvents([event])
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
