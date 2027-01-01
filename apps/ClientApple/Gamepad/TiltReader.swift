import CoreMotion
import UIKit

typealias TiltSample = @MainActor (Double, Double, TimeInterval) -> Void

@MainActor
protocol TiltSensor: AnyObject {
    var isAvailable: Bool { get }
    func start(in view: UIView, interval: TimeInterval, receive: @escaping TiltSample)
    func stop()
}

@MainActor
private final class DeviceTiltSensor: TiltSensor {
    private let manager = CMMotionManager()
    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start(in view: UIView, interval: TimeInterval, receive: @escaping TiltSample) {
        manager.deviceMotionBody = view
        manager.deviceMotionUpdateInterval = interval
        manager.startDeviceMotionUpdates(to: .main) { motion, _ in
            guard let motion else { return }
            let gravity = motion.gravity
            let time = motion.timestamp
            MainActor.assumeIsolated { receive(gravity.x, gravity.y, time) }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        manager.deviceMotionBody = nil
    }
}

@MainActor
final class TiltSource {
    static let shared = TiltSource(sensor: DeviceTiltSensor())
    private static let interval: TimeInterval = 1.0 / 60
    private let sensor: any TiltSensor
    private var active: UUID?

    init(sensor: any TiltSensor) {
        self.sensor = sensor
    }

    var isAvailable: Bool { sensor.isAvailable }

    func start(_ id: UUID, in view: UIView, change: @escaping @MainActor (Double) -> Void) {
        guard isAvailable else { return }
        stopSensor()
        active = id
        sensor.start(in: view, interval: Self.interval) { [weak self] x, y, _ in
            guard let self, active == id, x.isFinite, y.isFinite else { return }
            change(TiltSteering.share(gravityX: x, gravityY: y))
        }
    }

    func stop(_ id: UUID) {
        if active == id { stopSensor() }
    }

    private func stopSensor() {
        if active != nil { sensor.stop() }
        active = nil
    }
}

@MainActor
final class TiltReader {
    static var isAvailable: Bool { TiltSource.shared.isAvailable }
    private let source: TiltSource
    private let id = UUID()

    init(source: TiltSource = .shared) {
        self.source = source
    }

    isolated deinit { source.stop(id) }

    func start(in view: UIView, onChange: @escaping @MainActor (Double) -> Void) {
        source.start(id, in: view, change: onChange)
    }

    func stop() { source.stop(id) }
}
