import CoreGraphics
import CoreProtocol

struct BlockedPlace: Equatable, Sendable {
    let frame: CGRect
    let content: CGRect
    let isPage: Bool
    var zoomPill: CGRect?
}

extension WorkspaceLayoutRects {
    var withoutControls: Self {
        guard let controlArea else {
            return self
        }
        let isFull = pose == .full
        return Self(
            pose: pose,
            videoFrame: isFull ? videoFrame.union(controlArea) : videoFrame,
            trackpadFrame: isFull ? nil : controlArea,
            creaseFrame: creaseFrame
        )
    }
}

extension FoldGeometryAdapter {
    static let blockedColumn: CGFloat = 420
    static let blockedCard: CGFloat = 480
    private static let roomAboveTheButtons: CGFloat = 300
    private static let widthBesideTheButtons: CGFloat = 320
    private static let lowestCard: CGFloat = 130

    static func blockedPlace(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        keepsZoom: Bool
    ) -> BlockedPlace {
        let center = toolButtonCenter(for: layout, snapshot: snapshot)
        let button = CGRect.square(at: center, side: toolButtonSize)
        let side = side(of: center, in: snapshot)
        let pill = keepsZoom
            ? pillRow(in: layout, snapshot: snapshot, hasSwapButton: false).map { zoomPill(in: $0, snapshot: snapshot) }
            : nil
        func place(clearOf kept: CGRect) -> (content: CGRect, isRoomy: Bool) {
            layout.trackpadFrame.map { page(in: side.intersection($0), clearOf: kept, snapshot: snapshot) }
                ?? card(in: side, clearOf: kept, snapshot: snapshot)
        }
        let withPill = pill.map { place(clearOf: button.union($0)) }
        let keepsPill = withPill?.isRoomy == true
        let content = (keepsPill ? withPill : nil)?.content ?? place(clearOf: button).content
        return BlockedPlace(
            frame: layout.trackpadFrame ?? content,
            content: content,
            isPage: layout.trackpadFrame != nil,
            zoomPill: keepsPill ? pill : nil
        )
    }

    private static func page(
        in area: CGRect,
        clearOf kept: CGRect,
        snapshot: FoldGeometrySnapshot
    ) -> (content: CGRect, isRoomy: Bool) {
        let column = area.insetBy(dx: max(0, (area.width - blockedColumn) / 2) - toolListGap, dy: 0)
        guard kept.maxX > column.minX, kept.minX < column.maxX else {
            return (area, true)
        }
        let above = area.divided(atDistance: max(0, kept.minY - toolListGap - area.minY), from: .minYEdge).slice
        guard above.height < roomAboveTheButtons else {
            return (above, true)
        }
        let beside = beside(kept, in: area, snapshot: snapshot)
        return (beside, beside.width >= widthBesideTheButtons)
    }

    private static func card(
        in side: CGRect,
        clearOf kept: CGRect,
        snapshot: FoldGeometrySnapshot
    ) -> (content: CGRect, isRoomy: Bool) {
        let half = CGRect(x: side.minX, y: side.midY, width: side.width, height: side.height / 2 - toolListGap)
        let beside = beside(kept, in: half, snapshot: snapshot)
        guard beside.width < widthBesideTheButtons else {
            return (beside, true)
        }
        let above = half.divided(atDistance: max(0, kept.minY - toolListGap - half.minY), from: .minYEdge).slice
        return (above, above.height >= lowestCard)
    }

    private static func beside(_ kept: CGRect, in area: CGRect, snapshot: FoldGeometrySnapshot) -> CGRect {
        snapshot.isLeftHanded
            ? area.cut(from: kept.maxX + toolListGap, to: area.maxX)
            : area.cut(from: area.minX, to: kept.minX - toolListGap)
    }
}

extension SessionPlaces {
    func blocked(by reason: InputBlockReason) -> Self {
        var free = snapshot
        free.hasGamepad = false
        return Self(
            layout: layout.withoutControls,
            snapshot: free,
            panel: panel,
            block: reason,
            panelKeepsMessages: panelKeepsMessages
        )
    }

    var blockedPlace: BlockedPlace? {
        guard panel == nil, let block else {
            return nil
        }
        return FoldGeometryAdapter.blockedPlace(in: layout, snapshot: snapshot, keepsZoom: block == .viewOnly)
    }
}
