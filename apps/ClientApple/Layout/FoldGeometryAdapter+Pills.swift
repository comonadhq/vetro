import CoreGraphics

extension FoldGeometryAdapter {
    static let pillHeight: CGFloat = 44
    static let zoomPillWidth: CGFloat = 54
    private static let shortestFitPill: CGFloat = 120

    static func pillRow(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hasSwapButton: Bool,
        hasFitPill: Bool = false
    ) -> CGRect? {
        guard !snapshot.hasGamepad else {
            return nil
        }
        let center = toolButtonCenter(for: layout, snapshot: snapshot)
        let buttons = buttonsFrame(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
        let board = layout.trackpadFrame ?? layout.videoFrame
        let free = side(of: center, in: snapshot).intersection(board)
        let area = free.insetBy(dx: toolButtonInset, dy: toolButtonInset)
        guard !area.isNull else {
            return nil
        }
        let isBesideTheButton = center.y >= area.midY
        let left = isBesideTheButton && snapshot.isLeftHanded ? buttons.maxX + toolListGap : area.minX
        let right = isBesideTheButton && !snapshot.isLeftHanded ? buttons.minX - toolListGap : area.maxX
        var row = CGRect(
            x: left,
            y: isBesideTheButton ? center.y - pillHeight / 2 : area.maxY - pillHeight,
            width: max(0, right - left),
            height: pillHeight
        )
        for panel in layout.keyboard?.panels ?? [] where panel.intersects(row) {
            row = panel.midX < row.midX
                ? row.cut(from: panel.maxX + toolListGap, to: row.maxX)
                : row.cut(from: row.minX, to: panel.minX - toolListGap)
        }
        let pills = [zoomPill(in: row, snapshot: snapshot), hasFitPill ? fitPill(in: row, snapshot: snapshot) : nil]
            .compactMap(\.self)
        let handles = handleFrames(in: layout, snapshot: snapshot).filter { handle in
            pills.contains(where: handle.intersects)
        }
        if let top = handles.map(\.minY).min() {
            row.origin.y = top - pillHeight
        }
        guard row.width >= zoomPillWidth, free.contains(row), !row.intersects(buttons),
              layout.shortcutBarFrame?.intersects(row) != true
        else {
            return nil
        }
        return row
    }

    static func zoomPill(in row: CGRect, snapshot: FoldGeometrySnapshot) -> CGRect {
        CGRect(
            x: snapshot.isLeftHanded ? row.minX : row.maxX - zoomPillWidth,
            y: row.minY,
            width: zoomPillWidth,
            height: row.height
        )
    }

    static func fitPill(in row: CGRect, snapshot: FoldGeometrySnapshot) -> CGRect? {
        let zoom = zoomPill(in: row, snapshot: snapshot)
        let rest = snapshot.isLeftHanded
            ? row.cut(from: zoom.maxX + toolListGap, to: row.maxX)
            : row.cut(from: row.minX, to: zoom.minX - toolListGap)
        return rest.width >= shortestFitPill ? rest : nil
    }
}

extension SessionPlaces {
    static let shortestGuideCard: CGFloat = 76
    static let tallMessage: CGFloat = 120

    var pillRow: CGRect? {
        guard panel == nil, block == nil, !isSpeedCardOpen, !isComposing, !isPasswordBarOpen,
              let row = FoldGeometryAdapter.pillRow(
                  in: layout,
                  snapshot: snapshot,
                  hasSwapButton: hasSwapButton,
                  hasFitPill: hasFitPill
              )
        else {
            return nil
        }
        let spot = trackpadSpot
        let cards = [guideCardHeight, spot == nil ? nil : messageHeight].compactMap(\.self)
        guard let height = cards.max(), let trackpad = layout.trackpadFrame,
              row.minY - (spot?.top ?? trackpad.minY) < height
        else {
            return row
        }
        return nil
    }

    var fitPill: CGRect? {
        hasFitPill ? pillRow.flatMap { FoldGeometryAdapter.fitPill(in: $0, snapshot: snapshot) } : nil
    }

    var zoomPill: CGRect? {
        blockedPlace?.zoomPill ?? pillRow.map { FoldGeometryAdapter.zoomPill(in: $0, snapshot: snapshot) }
    }
}
