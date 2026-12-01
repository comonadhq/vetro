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
        onDeactivate: @escaping @MainActor () -> Void,
        onBackground: @escaping @MainActor () -> Void
    ) {
        let center = NotificationCenter.default
        let resignObserver = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                onDeactivate()
            }
        }
        let backgroundObserver = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                onBackground()
            }
        }
        observers = [
            LifecycleObserverToken(resignObserver),
            LifecycleObserverToken(backgroundObserver)
        ]
    }

    func installCoversSynchronously(in windows: [UIWindow]? = nil) {
        let targets = windows ?? activeApplicationWindows()
        for window in targets where !window.isHidden {
            let key = ObjectIdentifier(window)
            let cover: UIView
            if let existing = coversByWindowID[key], existing.superview === window {
                cover = existing
            } else {
                let view = UIView(frame: window.bounds)
                view.backgroundColor = .systemBackground
                view.isOpaque = true
                view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                view.accessibilityIdentifier = Self.coverAccessibilityIdentifier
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
