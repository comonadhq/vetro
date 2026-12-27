import UIKit

private final class LifecycleObserverToken: @unchecked Sendable {
    private let token: NSObjectProtocol

    init(_ token: NSObjectProtocol) {
        self.token = token
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

@MainActor
final class WindowPrivacyCoverCoordinator {
    static let coverAccessibilityIdentifier = "vetro.windowPrivacyCover"

    private var coversByWindowID: [ObjectIdentifier: UIView] = [:]
    private var observers: [LifecycleObserverToken] = []

    func observeSceneDeactivation(
        onDeactivate: @escaping @MainActor (UIWindowScene?) -> Void,
        onBackground: @escaping @MainActor (UIWindowScene?) -> Void
    ) {
        let center = NotificationCenter.default
        let deactivateObserver = center.addObserver(
            forName: UIScene.willDeactivateNotification,
            object: nil,
            queue: nil
        ) { notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated {
                onDeactivate(scene)
            }
        }
        let backgroundObserver = center.addObserver(
            forName: UIScene.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated {
                onBackground(scene)
            }
        }
        observers = [
            LifecycleObserverToken(deactivateObserver),
            LifecycleObserverToken(backgroundObserver)
        ]
    }

    func installCoversSynchronously(in windows: [UIWindow]? = nil) {
        let targets = windows ?? activeApplicationWindows()
        for window in targets where !window.isHidden && !(window is BadgeWindow) {
            let key = ObjectIdentifier(window)
            let cover: UIView
            if let existing = coversByWindowID[key], existing.superview === window {
                cover = existing
            } else {
                let view = Self.makeCover(frame: window.bounds)
                window.addSubview(view)
                coversByWindowID[key] = view
                cover = view
            }
            cover.frame = window.bounds
            window.bringSubviewToFront(cover)
            window.layoutIfNeeded()
        }
        pruneOrphanedCovers()
    }

    private static func makeCover(frame: CGRect) -> UIView {
        let mark = UIImageView(image: UIImage(named: "VetroMarkLight")?.withRenderingMode(.alwaysTemplate))
        mark.tintColor = .secondaryLabel
        mark.contentMode = .scaleAspectFit
        mark.frame.size = CGSize(width: 72, height: 72)
        mark.center = CGPoint(x: frame.midX, y: frame.midY)
        mark.autoresizingMask = [
            .flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin
        ]
        let cover = UIView(frame: frame)
        cover.backgroundColor = .systemBackground
        cover.isOpaque = true
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.accessibilityIdentifier = coverAccessibilityIdentifier
        cover.addSubview(mark)
        return cover
    }

    func removeCovers() {
        for cover in coversByWindowID.values {
            cover.removeFromSuperview()
        }
        coversByWindowID.removeAll()
    }

    var hasInstalledCover: Bool {
        coversByWindowID.values.contains { $0.superview != nil }
    }

    private func activeApplicationWindows() -> [UIWindow] {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
    }

    private func pruneOrphanedCovers() {
        coversByWindowID = coversByWindowID.filter { $0.value.superview != nil }
    }
}
