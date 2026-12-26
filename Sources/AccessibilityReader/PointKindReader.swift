import CoreGraphics
import CoreProtocol
import Dispatch

public struct FoundPoint: Equatable, Sendable {
    let part: PointPart
    let processID: Int32
    let parent: AccessibilityElement?
    let isSelected: Bool

    public init(part: PointPart, processID: Int32, parent: AccessibilityElement? = nil, isSelected: Bool = false) {
        self.part = part
        self.processID = processID
        self.parent = parent
        self.isSelected = isSelected
    }
}

public protocol PointElementPort: Sendable {
    var now: ContinuousClock.Instant { get }
    func rest() async
    func element(at point: CGPoint, owner: Int32?) throws(AccessibilityFailure) -> AccessibilityElement?
    func foundPoint(_ element: AccessibilityElement, at point: CGPoint) throws(AccessibilityFailure) -> FoundPoint
}

public struct PointTarget: Sendable {
    let point: CGPoint
    let shownWindowOwner: Int32?
    let isShown: @Sendable () -> Bool

    public init(point: CGPoint, shownWindowOwner: Int32?, isShown: @escaping @Sendable () -> Bool) {
        self.point = point
        self.shownWindowOwner = shownWindowOwner
        self.isShown = isShown
    }
}

public actor PointKindReader {
    private static let budget = Duration.milliseconds(50)
    private static let longestStart = Duration.milliseconds(450)

    private let port: any PointElementPort
    private let queue = DispatchSerialQueue(label: "uk.co.comonad.vetro.host.pointkind", qos: .userInteractive)

    public init(port: any PointElementPort) {
        self.port = port
    }

    public func kind(of target: PointTarget) -> PointKind? {
        guard !Task.isCancelled, target.isShown() else {
            return nil
        }
        let deadline = port.now + Self.budget
        do {
            return try read(target, until: deadline)
        } catch {
            return .unknown
        }
    }

    public func betterKind(of target: PointTarget) async -> PointKind? {
        let end = port.now + Self.longestStart
        while port.now < end {
            await port.rest()
            guard !Task.isCancelled, target.isShown() else {
                return nil
            }
            do {
                let kind = try read(target, until: port.now + Self.budget)
                return kind == .unknown ? nil : kind
            } catch {
                guard error == .gone else {
                    return nil
                }
            }
        }
        return nil
    }

    private func read(_ target: PointTarget, until deadline: ContinuousClock.Instant) throws(AccessibilityFailure)
        -> PointKind? {
        guard var element = try port.element(at: target.point, owner: target.shownWindowOwner) else {
            return .unknown
        }
        var walk = PointKindRules.Walk(point: target.point, isShownWindow: target.shownWindowOwner != nil)
        var isSelected = false
        while !walk.isTooLong {
            guard !Task.isCancelled else {
                return nil
            }
            guard port.now < deadline else {
                return .unknown
            }
            let found = try port.foundPoint(element, at: target.point)
            if let owner = target.shownWindowOwner, found.processID != owner {
                return nil
            }
            isSelected = isSelected || found.isSelected
            switch walk.step(to: found.part) {
            case .secret:
                return nil
            case let .decided(kind):
                return kind == .text && isSelected ? .selected : kind
            case .goesOn:
                break
            }
            guard let parent = found.parent, parent != element else {
                break
            }
            element = parent
        }
        return walk.kindAtTheTop == .text && isSelected ? .selected : walk.kindAtTheTop
    }
}

public extension PointKindReader {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }
}
