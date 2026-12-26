import SwiftUI
import UIKit

@MainActor
protocol MicrophoneBadgeShowing: AnyObject {
    func show(for store: WorkspaceStore) -> Bool
    func hide()
}

@MainActor
final class MicrophoneBadgeWindow: MicrophoneBadgeShowing {
    private(set) var window: BadgeWindow?

    nonisolated init() {}

    func show(for store: WorkspaceStore) -> Bool {
        guard window == nil else {
            return true
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
        else {
            return false
        }
        let window = BadgeWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let root = BadgeController(rootView: MicrophoneBadge(store: store) { [weak window] in window?.badgeFrame = $0 })
        root.below = scene.keyWindow?.rootViewController
        root.view.backgroundColor = .clear
        window.rootViewController = root
        window.isHidden = false
        self.window = window
        return true
    }

    func hide() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
}

final class BadgeWindow: UIWindow {
    var badgeFrame = CGRect.zero

    override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
        badgeFrame.contains(point)
    }
}

private final class BadgeController: UIHostingController<MicrophoneBadge> {
    weak var below: UIViewController?

    override var childForStatusBarHidden: UIViewController? {
        below
    }

    override var childForStatusBarStyle: UIViewController? {
        below
    }

    override var childForHomeIndicatorAutoHidden: UIViewController? {
        below
    }

    override var childForScreenEdgesDeferringSystemGestures: UIViewController? {
        below
    }
}

struct MicrophoneBadge: View {
    nonisolated static let height: CGFloat = 50
    nonisolated static let widest: CGFloat = 400

    let store: WorkspaceStore
    let onFrame: (CGRect) -> Void

    var body: some View {
        ModeBadge(
            id: "microphone",
            title: "Microphone On",
            systemImage: "mic.fill",
            tint: .red,
            staysOpen: true,
            stopLabel: "Stop the Microphone",
            onStop: { store.stopMicrophoneOnTheBadge() }
        )
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
        .padding(.top, store.screenState.topRow)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
