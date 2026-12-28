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
    private let sensor: any TiltSensor
    private var steering: Listener?
    private var reflection: Listener?
    private var active: UUID?
    private var run = 0
    private var lastReflection: TimeInterval?

    struct Listener {
        let id: UUID
        weak var view: UIView?
        let purpose: TiltReader.Purpose
        let change: @MainActor (Double) -> Void
    }

    init(sensor: any TiltSensor) {
        self.sensor = sensor
    }

    var isAvailable: Bool { sensor.isAvailable }

    func add(_ listener: Listener) {
        guard isAvailable else { return }
        switch listener.purpose {
        case .steering: steering = listener
        case .reflection: reflection = listener
        }
        reconcile()
    }

    func remove(_ id: UUID) {
        if steering?.id == id { steering = nil }
        if reflection?.id == id { reflection = nil }
        reconcile()
    }

    private func reconcile() {
        if steering?.view == nil { steering = nil }
        if reflection?.view == nil { reflection = nil }
        let next = steering ?? reflection
        guard active != next?.id else { return }
        run &+= 1
        if active != nil { sensor.stop() }
        lastReflection = nil
        active = next?.id
        guard let next, let view = next.view else { return }
        let interval = next.purpose.interval
        sensor.start(in: view, interval: interval) { [weak self, run] x, y, time in
            guard let self, self.run == run, x.isFinite, y.isFinite, time.isFinite else { return }
            switch next.purpose {
            case .steering:
                next.change(TiltSteering.share(gravityX: x, gravityY: y))
            case .reflection:
                if let lastReflection, time - lastReflection < interval { return }
                lastReflection = time
                next.change(min(1, max(-1, x)))
            }
        }
    }
}

@MainActor
final class TiltReader {
    enum Purpose {
        case steering, reflection

        var interval: TimeInterval { self == .steering ? 1.0 / 60 : 1.0 / 15 }
    }

    static var isAvailable: Bool { TiltSource.shared.isAvailable }
    private let purpose: Purpose
    private let source: TiltSource
    private let id = UUID()

    init(_ purpose: Purpose, source: TiltSource = .shared) {
        self.purpose = purpose
        self.source = source
    }

    isolated deinit { source.remove(id) }

    func start(in view: UIView, onChange: @escaping @MainActor (Double) -> Void) {
        source.add(.init(id: id, view: view, purpose: purpose, change: onChange))
    }

    func stop() { source.remove(id) }
}
