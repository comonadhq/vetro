import CoreGraphics
import Dispatch

public struct PointRole: Equatable, Sendable {
    let role: String
    let parent: AccessibilityElement?

    public init(role: String, parent: AccessibilityElement? = nil) {
        self.role = role
        self.parent = parent
    }
}

public protocol ScrollPlacePort: Sendable {
    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement?
    func role(of element: AccessibilityElement) throws(AccessibilityFailure) -> PointRole
}

enum MapRule {
    static let maxLevels = 40

    private static let scrollers: Set = ["AXScrollArea", "AXWebArea"]

    static func isMap(_ rolesFromThePoint: [String]) -> Bool {
        rolesFromThePoint.first == "AXImage" && scrollers.isDisjoint(with: rolesFromThePoint)
    }
}

public actor ScrollPlaceReader {
    private let port: any ScrollPlacePort
    private let queue = DispatchSerialQueue(label: "uk.co.comonad.vetro.host.scrollplace", qos: .userInteractive)

    public init(port: any ScrollPlacePort) {
        self.port = port
    }

    public func isMap(at point: CGPoint) -> Bool {
        do {
            var roles: [String] = []
            var next = try port.element(at: point)
            while let element = next {
                let found = try port.role(of: element)
                roles.append(found.role)
                guard MapRule.isMap(roles), roles.count < MapRule.maxLevels, !Task.isCancelled else {
                    return false
                }
                next = found.parent
            }
            return MapRule.isMap(roles)
        } catch {
            return false
        }
    }
}

public extension ScrollPlaceReader {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }
}
