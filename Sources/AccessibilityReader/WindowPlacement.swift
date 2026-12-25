import CoreGraphics
import CoreProtocol

public enum WindowPlacement {
    static let titleBarHeight: CGFloat = 28

    public static func frames(for arrangement: WindowArrangement, in area: DisplayArea) -> [CGRect] {
        switch arrangement {
        case .one, .bringHere:
            [area.visible]
        case .two:
            halves(of: area.visible, split: split(of: area))
        }
    }

    public static func split(of area: DisplayArea) -> TwoWindowSplit {
        TwoWindowSplit(width: area.frame.width, height: area.frame.height)
    }

    static func halves(of area: CGRect, split: TwoWindowSplit) -> [CGRect] {
        switch split {
        case .sideBySide:
            let width = (area.width / 2).rounded(.down)
            return [
                CGRect(x: area.minX, y: area.minY, width: width, height: area.height),
                CGRect(x: area.minX + width, y: area.minY, width: area.width - width, height: area.height)
            ]
        case .stacked:
            let height = (area.height / 2).rounded(.down)
            return [
                CGRect(x: area.minX, y: area.minY, width: area.width, height: height),
                CGRect(x: area.minX, y: area.minY + height, width: area.width, height: area.height - height)
            ]
        }
    }

    static func centered(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(
            x: area.minX + max(0, ((area.width - size.width) / 2).rounded(.down)),
            y: area.minY + max(0, ((area.height - size.height) / 2).rounded(.down)),
            width: size.width,
            height: size.height
        )
    }

    static func broughtHere(_ frame: CGRect, from source: CGRect, to area: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
        return CGRect(
            x: place(frame.minX - source.minX, free: source.width - frame.width, into: area.width - size.width)
                + area.minX,
            y: place(frame.minY - source.minY, free: source.height - frame.height, into: area.height - size.height)
                + area.minY,
            width: size.width,
            height: size.height
        )
    }

    static func otherShare(of first: CGRect, in area: CGRect, split: TwoWindowSplit) -> CGRect {
        switch split {
        case .sideBySide:
            let left = min(first.maxX, area.maxX)
            return CGRect(x: left, y: area.minY, width: area.maxX - left, height: area.height)
        case .stacked:
            let top = min(first.maxY, area.maxY)
            return CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
        }
    }

    static func fits(_ frame: CGRect, in area: CGRect) -> Bool {
        let near = WindowBoardLimits.nearPoints
        return area.insetBy(dx: -near, dy: -near).contains(frame)
    }

    static func reachable(_ frame: CGRect, in areas: [DisplayArea]) -> CGRect {
        guard !areas.contains(where: { fits(titleBar(of: frame), in: $0.visible) }),
              let nearest = nearestDisplay(to: frame, in: areas)
        else {
            return frame
        }
        return inside(frame, nearest.visible)
    }

    static func returned(_ frame: CGRect, from home: DisplayArea, in areas: [DisplayArea]) -> CGRect {
        guard let now = areas.first(where: { $0.uuid == home.uuid }) else {
            return reachable(frame, in: areas)
        }
        let across = now.frame.minX - home.frame.minX
        let down = now.frame.minY - home.frame.minY
        let place = frame.offsetBy(dx: across, dy: down)
        let hasSameArea = now.visible == home.visible.offsetBy(dx: across, dy: down)
        let showsTitleBar = areas.contains { $0.visible.intersects(titleBar(of: place)) }
        return hasSameArea && showsTitleBar ? place : inside(place, now.visible)
    }

    private static func titleBar(of frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: min(frame.height, titleBarHeight))
    }

    static func inside(_ frame: CGRect, _ area: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
        return CGRect(
            x: min(max(frame.minX, area.minX), area.maxX - size.width),
            y: min(max(frame.minY, area.minY), area.maxY - size.height),
            width: size.width,
            height: size.height
        )
    }

    private static func nearestDisplay(to frame: CGRect, in areas: [DisplayArea]) -> DisplayArea? {
        display(of: frame, in: areas) ?? areas.min { gap(from: frame, to: $0.frame) < gap(from: frame, to: $1.frame) }
    }

    private static func gap(from frame: CGRect, to area: CGRect) -> CGFloat {
        let across = max(area.minX - frame.maxX, frame.minX - area.maxX, 0)
        let down = max(area.minY - frame.maxY, frame.minY - area.maxY, 0)
        return hypot(across, down)
    }

    public static func display(of frame: CGRect, in areas: [DisplayArea]) -> DisplayArea? {
        areas
            .filter { coveredArea(of: frame, on: $0) > 0 }
            .max { coveredArea(of: frame, on: $0) < coveredArea(of: frame, on: $1) }
    }

    private static func coveredArea(of frame: CGRect, on area: DisplayArea) -> CGFloat {
        let covered = area.frame.intersection(frame)
        return covered.isNull ? 0 : covered.width * covered.height
    }

    private static func place(_ offset: CGFloat, free: CGFloat, into newFree: CGFloat) -> CGFloat {
        guard free > 0, newFree > 0 else {
            return 0
        }
        return (min(max(offset / free, 0), 1) * newFree).rounded(.down)
    }
}

extension CGRect {
    func isNear(_ other: CGRect) -> Bool {
        origin.isNear(other.origin) && size.isNear(other.size)
    }
}

extension CGPoint {
    func isNear(_ other: CGPoint) -> Bool {
        let near = WindowBoardLimits.nearPoints
        return abs(x - other.x) <= near && abs(y - other.y) <= near
    }
}

extension CGSize {
    func isNear(_ other: CGSize) -> Bool {
        let near = WindowBoardLimits.nearPoints
        return abs(width - other.width) <= near && abs(height - other.height) <= near
    }
}
