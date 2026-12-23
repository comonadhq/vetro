import SwiftUI
import UIKit

@MainActor
@Observable
final class KeyboardTouchController {
    let store: WorkspaceStore
    private(set) var engine = KeyTouchEngine()
    @ObservationIgnored private var deadlineTask: Task<Void, Never>?

    init(store: WorkspaceStore) {
        self.store = store
    }

    func began(id: Int, key: MacKeyboardView.Key, at time: TimeInterval) {
        apply(engine.began(
            id: id,
            key: key,
            holdAction: store.toolbarConfiguration.holdAction(forKeyID: key.id),
            isMouseButton: key.cap?.scancode == MacKeycodeMap.space && store.isSpaceTheMouseButton,
            at: time
        ))
    }

    func ended(id: Int, isOnKey: Bool) {
        apply(engine.ended(id: id, isOnKey: isOnKey))
    }

    func activate(_ key: MacKeyboardView.Key) {
        let id = store.makeTouchID()
        apply(engine.began(id: id, key: key, holdAction: .none, isMouseButton: false, at: 0))
        apply(engine.ended(id: id, isOnKey: true))
    }

    func cancelAll() {
        apply(engine.cancelAll())
    }

    private func apply(_ effects: [KeyTouchEngine.Effect]) {
        for effect in effects {
            switch effect {
            case let .press(role): store.press(role)
            case let .hold(action): store.hold(action)
            case let .release(modifier): store.endHeldOnScreenModifier(modifier)
            case let .mouseButton(isDown): store.setMouseButtonFromKey(isDown: isDown)
            }
        }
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
    let plan: KeyboardPlan

    func makeUIView(context _: Context) -> KeyboardTouchUIView {
        KeyboardTouchUIView(controller: controller, plan: plan)
    }

    func updateUIView(_ view: KeyboardTouchUIView, context _: Context) {
        view.plan = plan
    }
}

final class KeyboardTouchUIView: UIView {
    private let controller: KeyboardTouchController
    var plan: KeyboardPlan
    private var activeTouches: [ObjectIdentifier: (id: Int, key: MacKeyboardView.Key)] = [:]

    init(controller: KeyboardTouchController, plan: KeyboardPlan) {
        self.controller = controller
        self.plan = plan
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for KeyboardTouchUIView")
    }

    override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
        plan.panels.contains { $0.contains(point) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let key = plan.key(at: touch.location(in: self)) else {
                continue
            }
            let id = controller.store.makeTouchID()
            activeTouches[ObjectIdentifier(touch)] = (id, key)
            controller.began(id: id, key: key, at: CACurrentMediaTime())
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches {
            end(touch, isOnKey: { self.plan.isPoint(touch.location(in: self), on: $0) })
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with _: UIEvent?) {
        for touch in touches {
            end(touch, isOnKey: { _ in false })
        }
    }

    private func end(_ touch: UITouch, isOnKey: (MacKeyboardView.Key) -> Bool) {
        guard let active = activeTouches.removeValue(forKey: ObjectIdentifier(touch)) else {
            return
        }
        controller.ended(id: active.id, isOnKey: isOnKey(active.key))
    }
}
