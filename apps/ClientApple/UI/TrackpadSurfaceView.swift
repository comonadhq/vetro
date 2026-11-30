import CoreProtocol
import SwiftUI
import UIKit

struct TrackpadSurfaceView: UIViewRepresentable {
    let store: WorkspaceStore

    func makeUIView(context _: Context) -> TrackpadControlUIView {
        TrackpadControlUIView(store: store)
    }

    func updateUIView(_ uiView: TrackpadControlUIView, context _: Context) {
        uiView.store = store
    }
}

@MainActor
final class TrackpadControlUIView: UIView {
    var store: WorkspaceStore
    private var touchIdentifiers: [ObjectIdentifier: Int] = [:]
    private var nextTouchID = 1
    private var holdTimer: Timer?
    private let holdFeedback = UIImpactFeedbackGenerator(style: .medium)
    private let releaseFeedback = UIImpactFeedbackGenerator(style: .light)

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor.secondarySystemBackground
        layer.cornerRadius = 16
        clipsToBounds = true
        installIndirectPointerGestures()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for TrackpadControlUIView")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        let samples = makeSamples(from: touches)
        guard !samples.isEmpty else {
            return
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        let output = store.trackpadEngine.touchesBegan(
            samples,
            at: timestamp,
            surfaceSize: bounds.size,
            cursor: &store.cursorState
        )
        scheduleHoldTimerIfNeeded()
        handleOutput(output)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        let samples = makeSamples(from: touches)
        guard !samples.isEmpty else {
            return
        }
        let timestamp = event?.timestamp ?? CACurrentMediaTime()
        let output = store.trackpadEngine.touchesMoved(
            samples,
            at: timestamp,
            surfaceSize: bounds.size,
            cursor: &store.cursorState
        )
        handleOutput(output)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        let samples = makeSamples(from: touches)
        removeIdentifiers(for: touches)
        cancelHoldTimerIfIdle()
        guard !samples.isEmpty else {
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
        removeIdentifiers(for: touches)
        holdTimer?.invalidate()
        holdTimer = nil
        let output = store.trackpadEngine.cancelActiveTouches(cursor: &store.cursorState)
        handleOutput(output)
    }

    private func installIndirectPointerGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleIndirectHover(_:)))
        addGestureRecognizer(hover)
        let scrollPan = UIPanGestureRecognizer(target: self, action: #selector(handleIndirectScroll(_:)))
        scrollPan.allowedScrollTypesMask = .all
        scrollPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        addGestureRecognizer(scrollPan)
    }

    @objc private func handleIndirectHover(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else {
            return
        }
        let location = recognizer.location(in: self)
        let event = PhysicalPointerClassifier.pointerMoveEvent(
            location: location,
            in: bounds.size,
            cursor: &store.cursorState
        )
        Task { @MainActor [weak self] in
            await self?.store.applyTrackpadOutput(TrackpadGestureOutput(events: [event], haptic: nil))
        }
    }

    @objc private func handleIndirectScroll(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .changed else {
            return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let event = PhysicalPointerClassifier.mouseScrollEvent(
            deltaX: translation.x,
            deltaY: translation.y,
            isPrecise: true
        )
        Task { @MainActor [weak self] in
            await self?.store.applyTrackpadOutput(TrackpadGestureOutput(events: [event], haptic: nil))
        }
    }

    private func scheduleHoldTimerIfNeeded() {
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
                self.handleOutput(output)
            }
        }
    }

    private func cancelHoldTimerIfIdle() {
        if touchIdentifiers.isEmpty {
            holdTimer?.invalidate()
            holdTimer = nil
        }
    }

    private func handleOutput(_ output: TrackpadGestureOutput) {
        if let haptic = output.haptic {
            switch haptic {
            case .dragCueArmed:
                holdFeedback.impactOccurred()
            case .dragEnded:
                releaseFeedback.impactOccurred()
            }
        }
        guard !output.events.isEmpty else {
            return
        }
        Task { @MainActor [weak self] in
            await self?.store.applyTrackpadOutput(output)
        }
    }

    private func makeSamples(from touches: Set<UITouch>) -> [TrackpadTouchSample] {
        touches.compactMap { touch in
            let kind: PointerTouchKind = switch touch.type {
            case .indirectPointer:
                .indirectPointer
            case .pencil:
                .pencil
            default:
                .directTouch
            }
            guard PhysicalPointerClassifier.classify(touchKind: kind) == .fingerTrackpad else {
                return nil
            }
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

    private func removeIdentifiers(for touches: Set<UITouch>) {
        for touch in touches {
            touchIdentifiers.removeValue(forKey: ObjectIdentifier(touch))
        }
    }
}
