import UIKit

@MainActor
final class OrientationHold {
    static let shared = OrientationHold()

    private(set) var held: UIInterfaceOrientationMask?
    private weak var root: UIViewController?

    static func mask(for orientation: UIInterfaceOrientation, in size: CGSize) -> UIInterfaceOrientationMask? {
        guard size.width > size.height else {
            return nil
        }
        switch orientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .landscape
        }
    }

    static func mask(for window: UIWindow?) -> UIInterfaceOrientationMask? {
        window.flatMap { window in
            let orientation = window.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown
            return mask(for: orientation, in: window.bounds.size)
        }
    }

    func start(_ mask: UIInterfaceOrientationMask, in window: UIWindow?) {
        held = mask
        root = window?.rootViewController
        root?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    func end() {
        held = nil
        root?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

final class OrientationDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationHold.shared.held ?? (window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown)
    }
}
