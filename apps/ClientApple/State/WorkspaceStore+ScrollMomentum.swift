import CoreProtocol
import Foundation

enum ScrollInputSource: Hashable, Sendable {
    case trackpad
    case directPicture
}

struct ScrollDispatchTag: Equatable, Sendable {
    let coast: UInt64?
    let source: ScrollInputSource?

    static let none = ScrollDispatchTag(coast: nil, source: nil)

    static func coast(_ generation: UInt64) -> ScrollDispatchTag {
        ScrollDispatchTag(coast: generation, source: nil)
    }

    static func source(_ source: ScrollInputSource) -> ScrollDispatchTag {
        ScrollDispatchTag(coast: nil, source: source)
    }
}

extension WorkspaceStore {
    func resetScrollTrackingForBlockedInput() {
        cancelScrollMomentum()
        activeScrollBeganSources.removeAll()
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
            return
        }
        let ended = InputEvent.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .momentum(.ended))
        keyboardForwarder.recordEmittedEvents([ended])
        enqueueInputEvents([ended], scrollTag: .coast(scrollMomentumGeneration))
    }

    func shouldSendOrdinaryInput(
        _ event: InputEvent,
        revision surfaceRevision: UInt64,
        scrollTag: ScrollDispatchTag
    ) -> Bool {
        guard isEffectiveInputEnabled, isWorkspaceFocused, readyInputSurfaceRevision == surfaceRevision else {
            return false
        }
        if let momentumGeneration = scrollTag.coast, momentumGeneration != scrollMomentumGeneration {
            return false
        }
        if case .scroll(_, _, _, .active(.cancelled)) = event {
            guard let source = scrollTag.source, activeScrollBeganSources.contains(source) else {
                return false
            }
        }
        return true
    }

    func dispatchCancelledTouchOutput(
        _ output: TrackpadGestureOutput,
        scrollSource: ScrollInputSource = .trackpad
    ) {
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
                self.enqueueInputEvents([event], scrollTag: .coast(generation))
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
