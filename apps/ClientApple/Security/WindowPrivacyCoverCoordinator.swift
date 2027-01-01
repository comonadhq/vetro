import AVFoundation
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

    private var coversByWindowID: [ObjectIdentifier: PrivacyCoverView] = [:]
    private(set) var frost: PrivacyFrost?
    private var observers: [LifecycleObserverToken] = []
    private var settingObservers: [LifecycleObserverToken] = []
    private let hidesShapes: @MainActor () -> Bool

    init(
        hidesShapes: @escaping @MainActor () -> Bool = {
            UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled
        }
    ) {
        self.hidesShapes = hidesShapes
        settingObservers = [
            UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            UIAccessibility.darkerSystemColorsStatusDidChangeNotification
        ].map { name in
            LifecycleObserverToken(NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.followAccessibility()
                }
            })
        }
    }

    private func followAccessibility() {
        guard hidesShapes() else {
            return
        }
        frost = nil
        for cover in coversByWindowID.values {
            cover.showPlainPage()
        }
    }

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

    func installCoversSynchronously(
        in windows: [UIWindow]? = nil,
        cells: Int? = nil,
        picture: AVSampleBufferDisplayLayer? = nil,
        keepsFrost: Bool = false
    ) {
        let targets = windows ?? activeApplicationWindows()
        let hidesShapes = hidesShapes()
        for window in targets where !window.isHidden && !(window is BadgeWindow) {
            let key = ObjectIdentifier(window)
            let cover: PrivacyCoverView
            if let existing = coversByWindowID[key], existing.superview === window {
                cover = existing
            } else {
                let sample = hidesShapes ? nil : cells.flatMap {
                    keepsFrost ? frost : PrivacyFrostSampler.frost(of: window, cells: $0, picture: picture)
                }
                cover = PrivacyCoverView(frame: window.bounds, frost: sample)
                cover.accessibilityIdentifier = Self.coverAccessibilityIdentifier
                window.addSubview(cover)
                coversByWindowID[key] = cover
            }
            if window.isKeyWindow || frost == nil {
                frost = cover.frost
            }
            cover.frame = window.bounds
            window.bringSubviewToFront(cover)
            window.layoutIfNeeded()
        }
        pruneOrphanedCovers()
    }

    func frostOfTheScreen(
        cells: Int?,
        picture: AVSampleBufferDisplayLayer?,
        in windows: [UIWindow]? = nil
    ) -> PrivacyFrost? {
        guard !hidesShapes() else {
            return nil
        }
        guard !hasInstalledCover else {
            return frost
        }
        guard let cells,
              let window = (windows ?? activeApplicationWindows()).first(where: \.isKeyWindow)
        else {
            return nil
        }
        return PrivacyFrostSampler.frost(of: window.rootViewController?.view ?? window, cells: cells, picture: picture)
    }

    func removeCovers() {
        let covers = coversByWindowID.values
        coversByWindowID.removeAll()
        for cover in covers {
            guard !UIAccessibility.isReduceMotionEnabled else {
                cover.removeFromSuperview()
                continue
            }
            cover.isUserInteractionEnabled = false
            UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                cover.alpha = 0
            } completion: { _ in
                cover.removeFromSuperview()
            }
        }
    }

    func forgetFrost() {
        frost = nil
    }

    func closePagesAtOnce() {
        for window in activeApplicationWindows() where !(window is BadgeWindow) {
            window.rootViewController?.dismiss(animated: false)
        }
    }

    #if DEBUG
        func show(_ sample: PrivacyFrost?) {
            frost = sample
        }
    #endif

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
