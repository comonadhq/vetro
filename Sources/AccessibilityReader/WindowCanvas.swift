import CoreGraphics
import Foundation

public extension WindowInspection {
    var canvas: WindowCanvas? {
        guard complete, let drawing, let frame = drawing.frame else { return nil }
        return WindowCanvas(inspection: self, part: drawing, frame: frame)
    }

    func sameWindow(as other: Self) -> Bool {
        window == other.window && process == other.process
    }
}

public struct WindowCanvas: Sendable {
    let inspection: WindowInspection
    let part: ScreenPart
    public let frame: CGRect
    public var name: String { part.title.isEmpty ? part.help : part.title }

    static func accepts(_ part: ScreenPart) -> Bool {
        let name = part.title.isEmpty ? part.help : part.title
        guard let frame = part.frame, frame.width >= 100, frame.height >= 80, part.isEnabled,
              part.children.isEmpty, ["AXGroup", "AXLayoutArea", "AXCanvas"].contains(part.role) else { return false }
        return ["drawing area", "drawing canvas", "canvas", "sketch area"].contains(name.lowercased())
    }

    public func sameTarget(as other: Self) -> Bool {
        inspection.sameWindow(as: other.inspection) && part == other.part
    }

    public func contains(_ point: CGPoint, while allowed: @Sendable () -> Bool) -> Bool {
        guard frame.insetBy(dx: 3, dy: 3).contains(point), inspection.isCurrent(while: allowed),
              (try? inspection.port.screenPart(part.element)) == part,
              (try? inspection.port.element(at: point)) == part.element else { return false }
        return allowed()
    }

    public func stroke(percentages: [CGPoint]) -> [CGPoint]? {
        guard (2 ... 24).contains(percentages.count), frame.width <= 10000, frame.height <= 10000 else { return nil }
        var path: [CGPoint] = []
        for sample in percentages {
            let target = CGPoint(
                x: frame.minX + frame.width * sample.x / 100,
                y: frame.minY + frame.height * sample.y / 100
            )
            guard frame.insetBy(dx: 3, dy: 3).contains(target) else { return nil }
            if let last = path.last {
                let distance = hypot(target.x - last.x, target.y - last.y)
                guard distance >= 1 else { return nil }
                let count = Int(ceil(distance / 16))
                guard path.count + count <= 96 else { return nil }
                for index in 1 ..< count {
                    let part = CGFloat(index) / CGFloat(count)
                    path.append(CGPoint(
                        x: last.x + (target.x - last.x) * part,
                        y: last.y + (target.y - last.y) * part
                    ))
                }
            }
            path.append(target)
        }
        return path
    }
}
