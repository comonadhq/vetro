import SwiftUI
import UIKit

struct GamepadTouchView: UIViewRepresentable {
    let store: WorkspaceStore
    let layout: GamepadLayout
    let origin: CGPoint
    let isMoving: Bool
    let steersByTilt: Bool

    func makeUIView(context _: Context) -> GamepadTouchUIView {
        GamepadTouchUIView(store: store, layout: layout)
    }

    func updateUIView(_ view: GamepadTouchUIView, context _: Context) {
        view.store = store
        view.layout = layout
        view.origin = origin
        view.isMoving = isMoving
        view.steersByTilt = steersByTilt
    }

    static func dismantleUIView(_ view: GamepadTouchUIView, coordinator _: ()) {
        view.steersByTilt = false
    }
}

@MainActor
final class GamepadTouchUIView: UIView {
    var store: WorkspaceStore
    var layout: GamepadLayout
    var origin = CGPoint.zero
    var isMoving = false
    var steersByTilt = false {
        didSet {
            syncTilt()
        }
    }

    private struct Drag {
        let control: GamepadControl
        let grip: CGSize
    }

    private var drags: [ObjectIdentifier: Drag] = [:]
    private var tilt: TiltReader?
    private lazy var button = UIImpactFeedbackGenerator(style: .rigid, view: self)
    private lazy var trigger = UIImpactFeedbackGenerator(style: .heavy, view: self)
    private lazy var reset = UIImpactFeedbackGenerator(style: .soft, view: self)
    private lazy var edge = UIImpactFeedbackGenerator(style: .light, view: self)

    init(store: WorkspaceStore, layout: GamepadLayout) {
        self.store = store
        self.layout = layout
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable for GamepadTouchUIView")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent?) {
        let touches = touches.filter { store.startTouch($0, on: .gamepad) == .gamepad }
        guard !isMoving else {
            touches.forEach(grab)
            return
        }
        store.showInputBlockNotice()
        let fingers = fingers(touches)
        play { $0.began(fingers, in: self.layout) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let touches = touches.filter { store.owner(of: $0) == .gamepad }
        guard !isMoving else {
            touches.forEach(drag)
            return
        }
        let fingers = touches
            .flatMap { touch in self.fingers(event?.coalescedTouches(for: touch) ?? [touch], of: touch) }
        play { $0.moved(fingers) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent?) {
        lift(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with _: UIEvent?) {
        lift(touches)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncTilt()
        if window == nil {
            store.surfaceWentAway(.gamepad)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        event?.isFromAPointer == true ? nil : super.hitTest(point, with: event)
    }

    private func lift(_ touches: Set<UITouch>) {
        let owned = touches.filter { store.endTouch($0) == .gamepad }.map { ObjectIdentifier($0) }
        touches.forEach { drags[ObjectIdentifier($0)] = nil }
        if !isMoving {
            play { $0.ended(owned.map(\.hashValue)) }
        }
    }

    private func play(_ change: (inout GamepadTouchEngine) -> Void) {
        switch store.useGamepad({ change(&$0.engine) }) {
        case .button: button.impactOccurred(intensity: 0.7)
        case .trigger: trigger.impactOccurred(intensity: 1)
        case .triggerReset: reset.impactOccurred(intensity: 0.5)
        case .edge: edge.impactOccurred(intensity: 0.5)
        case nil: break
        }
    }

    private func fingers(_ touches: Set<UITouch>) -> [GamepadTouchEngine.Finger] {
        touches.flatMap { fingers([$0], of: $0) }
    }

    private func fingers(_ samples: [UITouch], of touch: UITouch) -> [GamepadTouchEngine.Finger] {
        samples.map { GamepadTouchEngine.Finger(id: ObjectIdentifier(touch).hashValue, place: place(of: $0)) }
    }

    private func place(of touch: UITouch) -> CGPoint {
        let place = touch.preciseLocation(in: self)
        return CGPoint(x: place.x + origin.x, y: place.y + origin.y)
    }

    private func grab(_ touch: UITouch) {
        let place = place(of: touch)
        guard let control = layout.control(at: place), !drags.values.contains(where: { $0.control == control }) else {
            return
        }
        let frame = layout.frame(of: control)
        let grip = CGSize(width: frame.midX - place.x, height: frame.midY - place.y)
        drags[ObjectIdentifier(touch)] = Drag(control: control, grip: grip)
    }

    private func drag(_ touch: UITouch) {
        guard let drag = drags[ObjectIdentifier(touch)] else {
            return
        }
        let place = place(of: touch)
        store.moveGamepadControl(
            drag.control,
            to: CGPoint(x: place.x + drag.grip.width, y: place.y + drag.grip.height),
            in: layout
        )
    }

    var isTiltOn: Bool {
        tilt != nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncTilt()
    }

    private func syncTilt() {
        let mask = steersByTilt ? OrientationHold.mask(for: window) : nil
        guard (mask != nil) != isTiltOn else {
            return
        }
        guard let mask else {
            tilt?.stop()
            tilt = nil
            OrientationHold.shared.end()
            store.useGamepad { $0.tilt = 0 }
            return
        }
        let reader = TiltReader(.steering)
        tilt = reader
        OrientationHold.shared.start(mask, in: window)
        reader.start(in: self) { [weak self, weak reader] share in
            guard let self, let reader, tilt === reader, store.playsWithGamepad, store.showsGamepadControls else {
                return
            }
            store.useGamepad { $0.tilt = share }
        }
    }
}

private extension UIEvent {
    var isFromAPointer: Bool {
        switch type {
        case .hover, .scroll, .transform: true
        default: !buttonMask.isEmpty
        }
    }
}
