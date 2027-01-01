import CoreGraphics

struct MessageSpot: Equatable, Sendable {
    let area: CGRect
    var start: CGFloat = 0
    var isOnTrackpad = false

    var top: CGFloat {
        area.minY + start
    }

    func ending(at bottom: CGFloat) -> Self {
        Self(
            area: area.divided(atDistance: max(0, bottom - area.minY), from: .minYEdge).slice,
            start: start,
            isOnTrackpad: isOnTrackpad
        )
    }
}

extension SessionPlaces {
    var hasMessageOnTrackpad: Bool {
        messageHeight != nil && trackpadSpot != nil
    }

    var messageSpot: MessageSpot {
        guard let spot = trackpadSpot else {
            let picture = areaOnThePicture
            let card = blockedPlace.flatMap { $0.isPage ? nil : $0.frame.minY - FoldGeometryAdapter.toolListGap }
            return card.map { MessageSpot(area: picture).ending(at: $0) } ?? MessageSpot(area: picture)
        }
        guard let row = pillRow else {
            return spot
        }
        let hasRoom = row.minY - spot.area.minY >= FoldGeometryAdapter.lowestBannerArea
        return hasRoom ? spot.ending(at: row.minY) : MessageSpot(area: areaOnThePicture)
    }

    var trackpadSpot: MessageSpot? {
        guard layout.pose != .full, !snapshot.hasGamepad, snapshot.phoneKeyboardHeight == nil,
              !isSpeedCardOpen, block == nil, panel == nil, let trackpad = layout.trackpadFrame
        else {
            return nil
        }
        let insets = FoldGeometryAdapter.guideCardInsets(in: layout, snapshot: snapshot, hasSwapButton: hasSwapButton)
        let badgeEnd = snapshot.badgeRow > 0 ? snapshot.safeArea.top + snapshot.badgeRow : 0
        let top = max(layout.dividerFrame?.maxY ?? trackpad.minY, badgeEnd)
        let handles = FoldGeometryAdapter.handleFrames(in: layout, snapshot: snapshot).filter(trackpad.intersects)
        let bottom = handles.map(\.minY).min() ?? trackpad.maxY
        let highest = layout.pose == .split && !keepsPictureFree ? min(areaOnThePicture.minY, top) : top
        guard bottom - highest >= FoldGeometryAdapter.lowestBannerArea else {
            return nil
        }
        return MessageSpot(
            area: CGRect(
                x: trackpad.minX + insets.leading,
                y: highest,
                width: trackpad.width - insets.leading - insets.trailing,
                height: bottom - highest
            ),
            start: top - highest,
            isOnTrackpad: true
        )
    }

    private var areaOnThePicture: CGRect {
        FoldGeometryAdapter.bannerArea(
            in: layout,
            snapshot: snapshot,
            hasSwapButton: hasSwapButton,
            hasFitPill: hasFitPill
        )
    }
}
