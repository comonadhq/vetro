import UIKit

@MainActor
final class OrientationHold {
    static let shared = OrientationHold()

    private(set) var held: UIInterfaceOrientationMask?
    private weak var root: UIViewController?

    func start(in view: UIView) {
        let orientation = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown
        guard orientation != .unknown else {
            return
        }
        held = UIInterfaceOrientationMask(rawValue: 1 << UInt(orientation.rawValue))
        root = view.window?.rootViewController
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
