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

    static func owner(at point: CGPoint, in frontToBack: [ListedWindow], ownPID: Int32) -> Self {
        let there = frontToBack.filter { $0.bounds.contains(point) }
        guard there.contains(where: { $0.ownerPID == ownPID }) else {
            return .anyApp
        }
        let target = there.first { $0.ownerPID != ownPID || $0.layer != clickThroughLayer }
        return target.map { ofWindow(ownerPID: $0.ownerPID, ownPID: ownPID) } ?? .ownApp
    }

    static func ofWindow(ownerPID: Int32, ownPID: Int32) -> Self {
        ownerPID == ownPID ? .ownApp : .app(ownerPID)
    }

    static func current(at point: CGPoint) -> Self {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: AnyObject]] ?? []
        return owner(at: point, in: list.compactMap(ListedWindow.init), ownPID: getpid())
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
