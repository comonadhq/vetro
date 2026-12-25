import CoreGraphics

extension FoldGeometrySnapshot {
    func playing(hasGamepad: Bool) -> Self {
        guard hasGamepad else {
            return self
        }
        var next = sizingTheDisplay(hasGamepad: true)
        next.hasGamepad = true
        next.isKeyboardShown = false
        next.showsShortcutBar = false
        return next
    }

    func sizingTheDisplay(hasGamepad: Bool) -> Self {
        guard hasGamepad else {
            return self
        }
        let hasLowerHalf = observation.divisionRegion?.orientation == .horizontal
        var next = self
        next.view = containerSize.height > containerSize.width || hasLowerHalf ? .split : .full
        return next
    }
}

extension FoldGeometryAdapter {
    static func gamepadArea(of layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGRect {
        let margin = GamepadLayout.sideMargin
        let safeArea = snapshot.safeArea
        let board = layout.trackpadFrame ?? CGRect(
            x: 0,
            y: safeArea.top,
            width: snapshot.containerSize.width,
            height: snapshot.containerSize.height - safeArea.top
        )
        let left = max(board.minX, safeArea.leading, margin)
        let right = min(board.maxX, snapshot.containerSize.width - max(safeArea.trailing, margin))
        let bottom = min(board.maxY, snapshot.containerSize.height - safeArea.bottom)
        return CGRect(x: left, y: board.minY, width: right - left, height: bottom - board.minY)
    }

    static func topRow(of layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGFloat {
        layout.pose == .full && snapshot.hasGamepad ? GamepadLayout.topBar.height + GamepadLayout.gap : 0
    }

    static func toolButtonFrame(for layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGRect {
        let center = toolButtonCenter(for: layout, snapshot: snapshot)
        return CGRect(
            x: center.x - toolButtonSize / 2,
            y: center.y - toolButtonSize / 2,
            width: toolButtonSize,
            height: toolButtonSize
        )
    }
}
