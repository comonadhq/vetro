import CoreGraphics
import SwiftUI

extension FoldGeometryAdapter {
    static let widestBanner: CGFloat = 560
    static let handleSize = CGSize(width: 120, height: 30)
    private static let shortestToolList: CGFloat = 160
    private static let toolsWithDisplays = CGSize(width: 240, height: 565)
    static let lowestBannerArea: CGFloat = 70

    static func bannerArea(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hasSwapButton: Bool,
        hasFitPill: Bool = false
    ) -> CGRect {
        let picture = layout.videoFrame
        let sides = snapshot.coveredSides(of: picture)
        let safeTop = layout.pose == .full ? max(0, max(snapshot.safeArea.top, 8) - picture.minY) : 0
        let badgeEnd = snapshot.badgeRow > 0 ? snapshot.safeArea.top + snapshot.badgeRow - picture.minY : 0
        let top = max(safeTop + topRow(of: layout, snapshot: snapshot), badgeEnd)
        let whole = CGRect(
            x: picture.minX + sides.leading,
            y: picture.minY + top,
            width: picture.width - sides.leading - sides.trailing,
            height: max(0, picture.height - top)
        )
        let area = aboveControls(whole, in: layout, snapshot: snapshot)
        let kept = buttonsOnThePicture(
            in: layout,
            snapshot: snapshot,
            hasSwapButton: hasSwapButton,
            hasFitPill: hasFitPill
        ).insetBy(dx: -toolListGap, dy: -toolListGap)
        guard area.insetBy(dx: max(0, (area.width - widestBanner) / 2), dy: 0).intersects(kept) else {
            return area
        }
        let above = area.divided(atDistance: max(0, kept.minY - area.minY), from: .minYEdge).slice
        guard above.height < shortestToolList else {
            return above
        }
        let beside = snapshot.isLeftHanded
            ? area.divided(atDistance: kept.maxX - area.minX, from: .minXEdge).remainder
            : area.divided(atDistance: area.maxX - kept.minX, from: .maxXEdge).remainder
        return beside.width * beside.height > above.width * above.height ? beside : above
    }

    private static func buttonsOnThePicture(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hasSwapButton: Bool,
        hasFitPill: Bool
    ) -> CGRect {
        let buttons = buttonsFrame(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
        let pills = pillRow(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton, hasFitPill: hasFitPill)
            .map { hasFitPill ? $0 : zoomPill(in: $0, snapshot: snapshot) }
        return pills.map { $0.intersects(layout.videoFrame) ? buttons.union($0) : buttons } ?? buttons
    }

    private static func aboveControls(
        _ area: CGRect,
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> CGRect {
        let controls = [layout.shortcutBarFrame, layout.trackpadFrame].compactMap(\.self)
            + (layout.keyboard?.panels ?? [])
            + handleFrames(in: layout, snapshot: snapshot)
        let heights = controls.filter(area.intersects).map { $0.minY - toolListGap - area.minY }
        let height = heights.filter { $0 >= lowestBannerArea }.min() ?? area.height
        return area.divided(atDistance: height, from: .minYEdge).slice
    }

    static func handleFrames(in layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> [CGRect] {
        guard let keyboard = layout.keyboard else {
            return []
        }
        return keyboard.panels.map { panel in
            let bar = layout.shortcutBarFrame.flatMap { $0.maxY == panel.minY ? $0 : nil }
            let handle = CGRect(
                x: keyboard.free(in: panel).midX - handleSize.width / 2,
                y: (bar ?? panel).minY - handleSize.height,
                width: handleSize.width,
                height: handleSize.height
            )
            guard let crease = keptCrease(in: snapshot), crease.frame.intersects(handle) else {
                return handle
            }
            let besideX = snapshot.isLeftHanded ? crease.frame.minX - handle.width : crease.frame.maxX
            return crease.orientation == .vertical
                ? handle.offsetBy(dx: besideX - handle.minX, dy: 0)
                : handle.offsetBy(dx: 0, dy: crease.frame.minY - handle.maxY)
        }
    }

    static func hasKeyHalves(in snapshot: FoldGeometrySnapshot) -> Bool {
        var withKeys = snapshot
        withKeys.isKeyboardShown = true
        withKeys.phoneKeyboardHeight = nil
        return computeLayout(for: withKeys).keyboard?.arrangement == .halves
    }

    static func guideCardInsets(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hasSwapButton: Bool
    ) -> EdgeInsets {
        guard let trackpad = layout.trackpadFrame else {
            return EdgeInsets()
        }
        let buttons = buttonsFrame(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
        let sides = snapshot.coveredSides(of: trackpad)
        return EdgeInsets(
            top: 0,
            leading: snapshot.isLeftHanded ? buttons.maxX - trackpad.minX : sides.leading,
            bottom: 0,
            trailing: snapshot.isLeftHanded ? sides.trailing : trackpad.maxX - buttons.minX
        )
    }

    static func buttonsFrame(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hasSwapButton: Bool
    ) -> CGRect {
        let center = toolButtonCenter(for: layout, snapshot: snapshot)
        let tool = CGRect.square(at: center, side: toolButtonSize)
        guard hasSwapButton else {
            return tool
        }
        let swap = swapButtonCenter(from: center, in: layout, snapshot: snapshot)
        return tool.union(.square(at: swap, side: swapButtonSize + 2 * swapButtonMargin))
    }

    static func toolButtonCenter(for layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGPoint {
        let corner = toolCorner(for: layout, snapshot: snapshot)
        let radius = toolButtonSize / 2
        guard let crease = keptCrease(in: snapshot), crease.frame.intersects(.square(at: corner, side: toolButtonSize))
        else {
            return corner
        }
        switch crease.orientation {
        case .vertical:
            return CGPoint(
                x: snapshot.isLeftHanded ? crease.frame.maxX + radius : crease.frame.minX - radius,
                y: corner.y
            )
        case .horizontal:
            let above = crease.frame.minY - radius
            let hasRoomAbove = above - radius >= snapshot.safeArea.top
            return CGPoint(x: corner.x, y: hasRoomAbove ? above : crease.frame.maxY + radius)
        }
    }

    private static func toolCorner(for layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGPoint {
        let reach = toolButtonSize / 2 + toolButtonInset
        let size = snapshot.containerSize
        let lowest = size.height - snapshot.safeArea.bottom - reach
        let hasHalves = layout.keyboard?.arrangement == .halves
        if snapshot.hasGamepad {
            return CGPoint(x: (layout.trackpadFrame ?? layout.videoFrame).midX, y: lowest)
        }
        if layout.pose != .full, let trackpad = layout.trackpadFrame {
            return CGPoint(
                x: snapshot.isLeftHanded
                    ? max(trackpad.minX, snapshot.safeArea.leading) + reach
                    : min(trackpad.maxX, size.width - snapshot.safeArea.trailing) - reach,
                y: hasHalves ? trackpad.minY + reach : min(trackpad.maxY - reach, lowest)
            )
        }
        if hasHalves {
            return CGPoint(x: size.width / 2, y: lowest)
        }
        let keysTop = layout.shortcutBarFrame?.minY ?? layout.keyboard?.frame.minY ?? layout.videoFrame.maxY
        let left = max(layout.videoFrame.minX, snapshot.safeArea.leading) + reach
        let right = min(layout.videoFrame.maxX, size.width - snapshot.safeArea.trailing) - reach
        return CGPoint(
            x: snapshot.isLeftHanded ? left : right,
            y: max(
                snapshot.safeArea.top + toolButtonSize / 2,
                min(layout.videoFrame.maxY - reach, keysTop - reach, lowest)
            )
        )
    }

    static func toolListFrame(for button: CGPoint, snapshot: FoldGeometrySnapshot) -> CGRect {
        let radius = toolButtonSize / 2
        let isLeftHanded = snapshot.isLeftHanded
        let side = side(of: button, in: snapshot)
        let edge = isLeftHanded ? side.maxX - toolButtonInset : side.minX + toolButtonInset
        let top = side.minY + toolListGap
        let heightAbove = button.y - radius - toolListGap - top
        let near = isLeftHanded ? button.x + radius + toolListGap : button.x - radius - toolListGap
        let widthBeside = abs(near - edge)
        let fitsBeside = !snapshot.hasGamepad && widthBeside >= toolsWithDisplays.width
            && heightAbove < toolsWithDisplays.height
        guard heightAbove < shortestToolList || fitsBeside else {
            let handSide = isLeftHanded ? button.x - radius : button.x + radius
            let farSide = isLeftHanded ? side.minX + toolButtonInset : side.maxX - toolButtonInset
            let near = snapshot.hasGamepad ? farSide : handSide
            return CGRect(x: min(near, edge), y: top, width: abs(near - edge), height: heightAbove)
        }
        return CGRect(
            x: min(near, edge),
            y: top,
            width: widthBeside,
            height: side.maxY - toolListGap - top
        )
    }

    static func side(of point: CGPoint, in snapshot: FoldGeometrySnapshot) -> CGRect {
        let size = snapshot.containerSize
        let safeArea = snapshot.safeArea
        let top = safeArea.top + snapshot.badgeRow
        let safe = CGRect(
            x: safeArea.leading,
            y: top,
            width: size.width - safeArea.leading - safeArea.trailing,
            height: size.height - top - max(safeArea.bottom, snapshot.phoneKeyboardHeight ?? 0)
        )
        guard let crease = keptCrease(in: snapshot) else {
            return safe
        }
        let halves = switch crease.orientation {
        case .vertical:
            [
                safe.intersection(CGRect(x: 0, y: 0, width: crease.frame.minX, height: size.height)),
                safe.intersection(CGRect(x: crease.frame.maxX, y: 0, width: size.width, height: size.height))
            ]
        case .horizontal:
            [
                safe.intersection(CGRect(x: 0, y: 0, width: size.width, height: crease.frame.minY)),
                safe.intersection(CGRect(x: 0, y: crease.frame.maxY, width: size.width, height: size.height))
            ]
        }
        return halves.first { $0.insetBy(dx: -1, dy: -1).contains(point) } ?? safe
    }

    static func keptCrease(in snapshot: FoldGeometrySnapshot) -> FoldDivisionRegion? {
        activeClippedCrease(from: snapshot).map { crease in
            let isHorizontal = crease.orientation == .horizontal
            return FoldDivisionRegion(
                frame: crease.frame.insetBy(
                    dx: isHorizontal ? 0 : -creaseClearance,
                    dy: isHorizontal ? -creaseClearance : 0
                ),
                isActive: true
            )
        }
    }
}

extension CGRect {
    static func square(at center: CGPoint, side: CGFloat) -> CGRect {
        CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }
}
