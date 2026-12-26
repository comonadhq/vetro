import CoreMotion
import UIKit

@MainActor
final class TiltReader {
    static var isAvailable: Bool {
        CMMotionManager().isDeviceMotionAvailable
    }

    private let manager = CMMotionManager()

    func start(in view: UIView, onChange: @escaping @MainActor (Double) -> Void) {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else {
            return
        }
        manager.deviceMotionBody = view
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { motion, _ in
            guard let gravity = motion?.gravity else {
                return
            }
            MainActor.assumeIsolated {
                onChange(TiltSteering.share(gravityX: gravity.x, gravityY: gravity.y))
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
