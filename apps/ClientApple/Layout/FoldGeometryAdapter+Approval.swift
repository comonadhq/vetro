import CoreGraphics

struct ApprovalPlacement: Equatable, Sendable {
    let picture: CGRect
    let panel: CGRect
    var coversPicture = false
}

extension FoldGeometryAdapter {
    private static let smallestPictureWidth: CGFloat = 280
    private static let smallestPanelHeight: CGFloat = 300
    private static let smallestPanelHeightWithKeyboard: CGFloat = 520
    private static let panelHeightForShortText: CGFloat = 520
    private static let smallestGivingPictureHeight: CGFloat = 300

    static func approvalPlacement(
        for layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        isLargeText: Bool,
        needsKeyboard: Bool = false
    ) -> ApprovalPlacement {
        let whole = ApprovalPlacement(
            picture: layout.videoFrame,
            panel: belowTheBadge(belowTopInset(snapshot), snapshot: snapshot),
            coversPicture: true
        )
        guard !isLargeText else {
            return whole
        }
        let beside = isWide(snapshot) ? panelInColumn(snapshot) : panelOverControls(layout, snapshot: snapshot)
        guard let beside,
              beside.picture.width >= smallestPictureWidth,
              beside.panel.height >= (needsKeyboard ? smallestPanelHeightWithKeyboard : smallestPanelHeight)
        else {
            return whole
        }
        return beside
    }

    private static func isWide(_ snapshot: FoldGeometrySnapshot) -> Bool {
        snapshot.containerSize.width > snapshot.containerSize.height
            && !isHalfOpen(snapshot)
    }

    private static func panelInColumn(_ snapshot: FoldGeometrySnapshot) -> ApprovalPlacement {
        let area = belowTopInset(snapshot)
        let content = min(400, max(320, floor(0.42 * area.width)))
        let width = content + snapshot.safeArea.trailing
        let leading = snapshot.safeArea.leading
        return ApprovalPlacement(
            picture: CGRect(x: leading, y: area.minY, width: area.width - width - leading, height: area.height),
            panel: belowTheBadge(
                CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height),
                snapshot: snapshot
            )
        )
    }

    private static func belowTheBadge(_ panel: CGRect, snapshot: FoldGeometrySnapshot) -> CGRect {
        guard let badge = microphoneBadge(in: snapshot), badge.intersects(panel) else {
            return panel
        }
        return panel.divided(atDistance: badge.maxY - panel.minY, from: .minYEdge).remainder
    }

    static let badgeSize = CGSize(width: 400, height: 50)

    static func microphoneBadge(in snapshot: FoldGeometrySnapshot) -> CGRect? {
        guard snapshot.badgeRow > 0 else {
            return nil
        }
        let width = min(badgeSize.width, snapshot.containerSize.width)
        return CGRect(
            x: (snapshot.containerSize.width - width) / 2,
            y: snapshot.safeArea.top + snapshot.badgeRow - badgeSize.height,
            width: width,
            height: badgeSize.height
        )
    }

    private static func panelOverControls(
        _ layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> ApprovalPlacement? {
        var split = layout
        if layout.pose == .full || snapshot.phoneKeyboardHeight != nil || snapshot.zoom > 1 {
            var other = snapshot
            other.view = .split
            other.phoneKeyboardHeight = nil
            other.zoom = 1
            split = computeLayout(for: other)
        }
        let controls = split.controlFrames + [split.shortcutBarFrame].compactMap(\.self)
        guard split.pose != .full, let first = controls.first else {
            return nil
        }
        let panel = controls.dropFirst().reduce(first) { $0.union($1) }
        let given = isHalfOpen(snapshot) ? 0 : heightToGive(to: panel, from: split.videoFrame)
        let picture = split.videoFrame.divided(atDistance: given, from: .maxYEdge)
        return ApprovalPlacement(
            picture: picture.remainder,
            panel: belowTheBadge(given > 0 ? panel.union(picture.slice) : panel, snapshot: snapshot)
        )
    }

    private static func isHalfOpen(_ snapshot: FoldGeometrySnapshot) -> Bool {
        snapshot.observation.divisionRegion?.isActive == true
    }

    private static func heightToGive(to panel: CGRect, from picture: CGRect) -> CGFloat {
        let missing = max(0, panelHeightForShortText - panel.height)
        return picture.height - missing >= smallestGivingPictureHeight ? missing : 0
    }
}
