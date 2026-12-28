import CoreGraphics
import CoreProtocol
import Foundation

public enum WindowAdjustment: Sendable, Equatable {
    public enum Side: Sendable { case left, right }
    case center, fill, display(Int), tile(Side, display: Int?)

    public static let left = Self.tile(.left, display: nil)
    public static let right = Self.tile(.right, display: nil)

    fileprivate func destination(for frame: CGRect, in areas: [DisplayArea]) -> (DisplayArea, CGRect)? {
        guard let home = WindowPlacement.display(of: frame, in: areas), home.visible.width > 0,
              home.visible.height > 0 else { return nil }
        switch self {
        case .center:
            let centered = WindowPlacement.centered(frame.size, in: home.visible)
            return home.visible.contains(centered) ? (home, centered) : nil
        case .fill:
            return (home, home.visible)
        case let .tile(side, number):
            let area: DisplayArea
            if let number {
                guard number > 0, number <= areas.count else { return nil }
                area = areas[number - 1]
            } else {
                area = home
            }
            let halves = WindowPlacement.halves(of: area.visible, split: .sideBySide)
            return (area, halves[side == .left ? 0 : 1])
        case let .display(number):
            guard number > 0, number <= areas.count else { return nil }
            let area = areas[number - 1]
            return (area, WindowPlacement.broughtHere(frame, from: home.visible, to: area.visible))
        }
    }
}

public extension AccessibilityReader {
    func prepareWindowMove(
        _ intent: WindowAdjustment,
        for app: FrontApp,
        in areas: [DisplayArea],
        using windows: any WindowPort
    ) -> PreparedWindowMove? {
        guard !Task.isCancelled, app.canAsk, let first = windows.sightings().first, first.processID == app.processID,
              let window = try? WindowMatch.find(first, above: [], port: windows),
              !window.frame.isEmpty, window.frame.width.isFinite, window.frame.height.isFinite,
              let (area, target) = intent.destination(for: window.frame, in: areas),
              area.visible.contains(target), !target.isEmpty,
              window.frame.size == target.size || window.canResize else { return nil }
        let step = PreparedWindowMove(
            areas: areas,
            area: area,
            original: window.frame,
            proposed: target,
            title: window.title,
            windowID: first.windowID,
            processID: first.processID,
            element: window.element,
            windows: windows,
            focus: port
        )
        return step.isCurrent() ? step : nil
    }
}

public struct PreparedWindowMove: Equatable, Sendable {
    public let areas: [DisplayArea]
    public let area: DisplayArea
    public let original: CGRect
    public let proposed: CGRect
    public let title: String
    fileprivate let windowID: UInt32
    fileprivate let processID: Int32
    fileprivate let element: AccessibilityElement
    fileprivate let windows: any WindowPort
    fileprivate let focus: any AccessibilityPort
    private let id = UUID()

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    private func focused() -> Bool {
        guard !Task.isCancelled, let first = windows.sightings().first, first.windowID == windowID,
              first.processID == processID, (try? focus.isFrontmost(processID)) == true,
              (try? focus.focusedWindow(of: processID)) == element,
              let list = try? windows.windows(of: processID), !list.contains(where: \.isSheet),
              let live = list.first(where: { $0.element == element }) else { return false }
        return live.title == title && live.canMove && !live.isFullScreen
    }

    public func isCurrent(restoring: Bool = false) -> Bool {
        matches(restoring ? proposed : original)
    }

    private func matches(_ frame: CGRect) -> Bool {
        guard focused(), let live = try? windows.state(of: element), live.title == title,
              live.frame == frame else { return false }
        return live.canMove && !live.isFullScreen && !live.isSheet && (original.size == proposed.size || live.canResize)
    }

    public func apply(restoring: Bool, while allowed: () -> Bool) -> AskEnd {
        var current = restoring ? proposed : original
        let wanted = restoring ? original : proposed
        guard allowed(), matches(current), allowed() else { return .changed }
        do {
            if current.origin != wanted.origin {
                let fitting = CGSize(
                    width: min(current.width, wanted.width),
                    height: min(current.height, wanted.height)
                )
                if fitting != current.size {
                    try windows.setSize(fitting, of: element)
                    current.size = fitting
                    guard allowed(), matches(current), allowed() else { return .unconfirmed }
                }
                try windows.setPosition(wanted.origin, of: element)
                current.origin = wanted.origin
                guard allowed(), matches(current), allowed() else { return .unconfirmed }
            }
            if current.size != wanted.size {
                try windows.setSize(wanted.size, of: element)
            }
            return .done
        } catch {
            return .unconfirmed
        }
    }

    @concurrent
    public func confirmed(restoring: Bool) async -> Bool {
        do { try await Task.sleep(for: .milliseconds(240)) } catch { return false }
        return isCurrent(restoring: !restoring)
    }
}
