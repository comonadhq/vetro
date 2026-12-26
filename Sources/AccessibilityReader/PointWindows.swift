import ApplicationServices
import CoreGraphics
import Foundation

struct ListedWindow: Equatable, Sendable {
    let ownerPID: Int32
    let layer: Int
    let bounds: CGRect
}

enum PointOwner: Equatable, Sendable {
    case anyApp
    case app(Int32)
    case ownApp

    private static let clickThroughLayer = 25

    static func owner(
        at point: CGPoint,
        in frontToBack: [ListedWindow],
        ownPID: Int32,
        leavingOut isLeftOut: (Int32) -> Bool = { _ in false }
    ) -> Self {
        let there = frontToBack.filter { $0.bounds.contains(point) }
        guard there.contains(where: { $0.ownerPID == ownPID || isLeftOut($0.ownerPID) }) else {
            return .anyApp
        }
        let target = there.first { window in
            !isLeftOut(window.ownerPID) && (window.ownerPID != ownPID || window.layer != clickThroughLayer)
        }
        return target.map { ofWindow(ownerPID: $0.ownerPID, ownPID: ownPID) } ?? .ownApp
    }

    static func ofWindow(ownerPID: Int32, ownPID: Int32) -> Self {
        ownerPID == ownPID ? .ownApp : .app(ownerPID)
    }

    static func current(at point: CGPoint, leavingOut isLeftOut: (Int32) -> Bool) -> Self {
        owner(at: point, in: ListedWindow.onScreen(), ownPID: getpid(), leavingOut: isLeftOut)
    }

    func element(
        at point: CGPoint,
        timeoutSeconds: Float
    ) throws(AccessibilityFailure) -> AccessibilityElement? {
        let root: AXUIElement
        switch self {
        case .ownApp:
            return nil
        case .anyApp:
            root = AXUIElementCreateSystemWide()
        case let .app(processID):
            root = AXUIElementCreateApplication(processID)
            AXUIElementSetMessagingTimeout(root, timeoutSeconds)
        }
        var found: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &found)
        guard error != .noValue else {
            return nil
        }
        try SystemAccessibilityPort.check(error)
        return found.map(AccessibilityElement.init)
    }
}

extension ListedWindow {
    static func onScreen() -> [Self] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: AnyObject]] ?? []
        return list.compactMap(Self.init)
    }
}

private extension ListedWindow {
    init?(_ entry: [String: AnyObject]) {
        guard let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32,
              let layer = entry[kCGWindowLayer as String] as? Int,
              let size = entry[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: size)
        else {
            return nil
        }
        self.init(ownerPID: ownerPID, layer: layer, bounds: bounds)
    }
}
