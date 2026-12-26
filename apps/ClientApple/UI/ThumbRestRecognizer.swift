import UIKit

final class ThumbRestRecognizer: UIGestureRecognizer {
    private let surface: ScreenSurface
    private let store: @MainActor () -> WorkspaceStore?
    private var thumbs: [ObjectIdentifier: Int] = [:]

    init(surface: ScreenSurface, store: @escaping @MainActor () -> WorkspaceStore?) {
        self.surface = surface
        self.store = store
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
    }

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let store = store(), let width = view?.window?.bounds.width, !UIAccessibility.isVoiceOverRunning else {
            return
        }
        for touch in touches {
            let id = store.makeTouchID()
            thumbs[ObjectIdentifier(touch)] = id
            store.thumbLanded(
                ThumbRestEngine.Thumb(
                    id: id,
                    at: touch.location(in: nil),
                    routing: store.screenSetup.routing(on: surface),
                    landedAt: touch.timestamp
                ),
                width: width
            )
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        for touch in touches {
            if let id = thumbs[ObjectIdentifier(touch)] {
                store()?.thumbMoved(id: id, to: touch.location(in: nil))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        lift(touches.map(ObjectIdentifier.init))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        lift(touches.map(ObjectIdentifier.init))
    }

    override func reset() {
        super.reset()
        lift(Array(thumbs.keys))
    }

    private func lift(_ touches: [ObjectIdentifier]) {
        for id in touches.compactMap({ thumbs.removeValue(forKey: $0) }) {
            store()?.thumbLifted(id: id)
        }
        if thumbs.isEmpty, state == .possible {
            state = .failed
        }
    }
}
