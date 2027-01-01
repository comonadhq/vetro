import CoreGraphics

extension FoldGeometryAdapter {
    static func grownWithZoom(
        _ layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> WorkspaceLayoutRects {
        guard snapshot.zoom > 1, !snapshot.isPad, layout.creaseFrame == nil, !layout.canResizePicture,
              let trackpad = layout.trackpadFrame, trackpad.minY >= layout.videoFrame.maxY
        else {
            return layout
        }
        let picture = layout.videoFrame
        let spare = trackpad.height - minimumTrackpadHeight
        let half = (snapshot.containerSize.height - picture.minY) / 2 - picture.height
        let free = layout.keyboard == nil ? min(spare, half) : spare
        let growth = floor(min(picture.height * (snapshot.zoom - 1), free))
        guard growth > 0 else {
            return layout
        }
        var result = layout
        result.videoFrame.size.height += growth
        result.shortcutBarFrame = layout.shortcutBarFrame?.offsetBy(dx: 0, dy: growth)
        result.trackpadFrame = CGRect(
            x: trackpad.minX,
            y: trackpad.minY + growth,
            width: trackpad.width,
            height: trackpad.height - growth
        )
        return result
    }
}
