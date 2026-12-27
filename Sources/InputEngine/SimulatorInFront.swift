import CoreProtocol
import Foundation

public enum SimulatorInFront: Equatable, Sendable {
    case none
    case needsNewerXcode
    case ready(optionStaysDown: Bool)

    private static let deviceHub = "com.apple.dt.Devices"
    private static let simulatorApp = "com.apple.iphonesimulator"
    private static let firstDeviceHubWithTwoFingers = "27.3"

    public init(bundleID: String?, version: String?) {
        switch bundleID {
        case Self.deviceHub:
            let order = version?.compare(Self.firstDeviceHubWithTwoFingers, options: .numeric)
            self = order == .orderedSame || order == .orderedDescending
                ? .ready(optionStaysDown: false) : .needsNewerXcode
        case Self.simulatorApp:
            self = .ready(optionStaysDown: true)
        default:
            self = .none
        }
    }

    public var state: SimulatorState {
        switch self {
        case .none: .notInFront
        case .needsNewerXcode: .needsNewerXcode
        case .ready: .ready
        }
    }
}

public enum SimulatedScreenAnswer: Equatable, Sendable {
    case screen(SurfaceRect)
    case beside
    case noAnswer
}

public protocol SimulatorFinding: Sendable {
    func inFront() -> SimulatorInFront
    func screen(at point: GlobalPointerPoint) -> SimulatedScreenAnswer
}
