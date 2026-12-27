import SwiftUI
import UIKit

@MainActor
@Observable
final class KeyboardTouchController {
    let store: WorkspaceStore
    private let feedback: any KeyFeedbackPlaying
    private(set) var engine = KeyTouchEngine()
    @ObservationIgnored private var deadlineTask: Task<Void, Never>?
    @ObservationIgnored private var buttonDownsAtStart: [Int: Int] = [:] {
        didSet {
            store.macKeysChanged(isDown: !buttonDownsAtStart.isEmpty)
        }
    }

    init(store: WorkspaceStore, feedback: any KeyFeedbackPlaying) {
        self.store = store
        self.feedback = feedback
    }

    func plan(for placement: KeyboardPlacement, layer: MacKeyboardView.Layer? = nil) -> KeyboardPlan {
        KeyboardPlan(
            placement: placement,
            layer: layer ?? engine.layer,
            toolbar: store.toolbarConfiguration,
            arrowsClick: store.isSpaceTheMouseButton,
            isLeftHanded: store.isLeftHanded,
            languageCode: store.dictationLanguages.chipText
        )
    }

    func began(
        id: Int,
        at point: CGPoint,
        on placement: KeyboardPlacement,
        at time: TimeInterval,
        isPencil: Bool = false
    ) -> CGRect? {
        apply(engine.typeWaitingKeys())
        guard let placed = plan(for: placement).key(at: point) else {
            return nil
        }
        guard store.startTouch(id, isPencil: isPencil, on: .keys) != nil else {
            store.endTouch(id)
            return nil
        }
        began(id: id, key: placed.key, canBeMouseButton: true, at: time)
        return placed.frame
    }

    func ended(id: Int, isOnKey: Bool, at time: TimeInterval) {
        store.endTouch(id)
        let buttonDownsBefore = buttonDownsAtStart.removeValue(forKey: id)
        apply(engine.ended(
            id: id,
            isOnKey: isOnKey,
            didUsePointer: buttonDownsBefore != store.keyboardForwarder.pointerButtonDownCount,
            at: time
        ))
    }

    func activate(_ key: MacKeyboardView.Key) {
        guard key.role != .function else {
            engine.toggleFunctionLock()
            play([.wide])
            return
        }
        let id = store.makeTouchID()
        began(id: id, key: key, canBeMouseButton: false, at: 0)
        ended(id: id, isOnKey: true, at: 0)
    }

    private func began(id: Int, key: MacKeyboardView.Key, canBeMouseButton: Bool, at time: TimeInterval) {
        store.showInputBlockNotice()
        feedback.prepare(store.keyFeedback)
        if key.role == .function {
            play([.wide])
        }
        buttonDownsAtStart[id] = store.keyboardForwarder.pointerButtonDownCount
        apply(engine.began(
            id: id,
            key: key,
            context: KeyTouchEngine.Context(
                holdAction: store.toolbarConfiguration.holdAction(forKeyID: key.id),
                isLatched: key.modifier.map { store.keyboardForwarder.onScreenModifiers.contains($0) } ?? false,
                isMouseButton: canBeMouseButton
                    && key.cap?.scancode == MacKeycodeMap.space
                    && store.isSpaceTheMouseButton
            ),
            at: time
        ))
    }

    func cancelAll() {
        buttonDownsAtStart.keys.forEach { store.endTouch($0) }
        buttonDownsAtStart.removeAll()
        apply(engine.cancelAll())
    }

    private func play(_ sounds: [KeySound]) {
        let choice = store.keyFeedback
        guard !sounds.isEmpty, choice != .off, store.canUseOnScreenKeys, store.inputBlockReason == nil else {
            return
        }
        Task { [feedback] in
            feedback.play(sounds, as: choice)
        }
    }

    private func apply(_ effects: [KeyTouchEngine.Effect]) {
        for effect in effects {
            switch effect {
            case let .press(role): store.press(role)
            case let .repeatPress(role): store.repeatPress(role)
            case let .hold(action): store.hold(action)
            case let .release(modifier): store.endHeldOnScreenModifier(modifier)
            case let .mouseButton(isDown): store.setMouseButtonFromKey(isDown: isDown)
            }
        }
        play(KeySound.heard(in: effects))
        scheduleDeadline()
    }

    private func scheduleDeadline() {
        deadlineTask?.cancel()
        guard let deadline = engine.nextDeadline else {
            deadlineTask = nil
            return
        }
        deadlineTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline - CACurrentMediaTime())))
            guard let self, !Task.isCancelled else {
                return
            }
            apply(engine.advance(to: CACurrentMediaTime()))
        }
    }
}

struct KeyboardTouchView: UIViewRepresentable {
    let controller: KeyboardTouchController
    let placement: KeyboardPlacement

    func makeUIView(context _: Context) -> KeyboardTouchUIView {
        KeyboardTouchUIView(controller: controller, placement: placement)
    }

    func updateUIView(_ view: KeyboardTouchUIView, context _: Context) {
        view.placement = placement
    }
}

final class KeyboardTouchUIView: UIView {
    private let controller: KeyboardTouchController
    var placement: KeyboardPlacement
    private var activeTouches: [ObjectIdentifier: (id: Int, frame: CGRect)] = [:]

    init(controller: KeyboardTouchController, placement: KeyboardPlacement) {
        self.controller = controller
        self.placement = placement
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        addGestureRecognizer(PencilHover(store: { [weak controller] in controller?.store }, surface: .keys))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for KeyboardTouchUIView")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            controller.store.pencilHovers(isNear: false, on: .keys)
        }
    }

    override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
        let origin = placement.frame.origin
        return placement.panels.contains { $0.contains(CGPoint(x: point.x + origin.x, y: point.y + origin.y)) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches.sorted(by: { landingOrder(of: $0) < landingOrder(of: $1) }).pencilFirst {
            let id = controller.store.makeTouchID()
            let frame = controller.began(
                id: id,
                at: touch.location(in: self),
                on: placement,
                at: CACurrentMediaTime(),
                isPencil: touch.type == .pencil
            )
            activeTouches[ObjectIdentifier(touch)] = frame.map { (id, $0) }
        }
    }

    private func landingOrder(of touch: UITouch) -> (time: TimeInterval, rank: Int) {
        let key = controller.plan(for: placement).key(at: touch.location(in: self))?.key
        return (touch.timestamp, key?.changesOtherKeys == true ? 0 : 1)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches {
            guard let active = activeTouches.removeValue(forKey: ObjectIdentifier(touch)) else {
                continue
            }
            controller.ended(
                id: active.id,
                isOnKey: KeyboardPlan.isPoint(touch.location(in: self), on: active.frame),
                at: CACurrentMediaTime()
            )
        }
    }

    override func touchesCancelled(_: Set<UITouch>, with _: UIEvent?) {
        activeTouches.removeAll()
        controller.cancelAll()
    }
}
