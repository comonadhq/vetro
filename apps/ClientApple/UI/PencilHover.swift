import SwiftUI
import UIKit.UIGestureRecognizerSubclass

final class PencilHover: UIHoverGestureRecognizer {
    private let store: () -> WorkspaceStore?
    private let surface: TouchSurface

    init(store: @escaping () -> WorkspaceStore?, surface: TouchSurface) {
        self.store = store
        self.surface = surface
        super.init(target: nil, action: nil)
        allowedTouchTypes = [UITouch.TouchType.pencil.rawValue as NSNumber]
        addTarget(self, action: #selector(hoverChanged))
    }

    @objc private func hoverChanged() {
        store()?.pencilHovers(isNear: state == .began || state == .changed, on: surface)
    }
}

@MainActor
extension Collection<UITouch> {
    var pencilFirst: [UITouch] {
        filter { $0.type == .pencil } + filter { $0.type != .pencil }
    }
}

final class ControlTouchWatch: UIGestureRecognizer {
    var store: WorkspaceStore
    private var watched: Set<ObjectIdentifier> = []

    init(store: WorkspaceStore) {
        self.store = store
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with _: UIEvent) {
        for touch in touches.pencilFirst {
            watched.insert(ObjectIdentifier(touch))
            _ = store.startTouch(touch, on: .controls)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent) {
        forget(Set(touches.map { ObjectIdentifier($0) }))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with _: UIEvent) {
        forget(Set(touches.map { ObjectIdentifier($0) }))
    }

    override func reset() {
        super.reset()
        forget(watched)
    }

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }

    private func forget(_ touches: Set<ObjectIdentifier>) {
        watched.subtract(touches)
        let store = store
        Task { touches.forEach { store.endTouch($0) } }
        if watched.isEmpty, state == .possible {
            state = .failed
        }
    }
}

struct PalmGuard: UIGestureRecognizerRepresentable {
    let store: WorkspaceStore

    func makeUIGestureRecognizer(context _: Context) -> ControlTouchWatch {
        ControlTouchWatch(store: store)
    }

    func updateUIGestureRecognizer(_ recognizer: ControlTouchWatch, context _: Context) {
        recognizer.store = store
    }
}
