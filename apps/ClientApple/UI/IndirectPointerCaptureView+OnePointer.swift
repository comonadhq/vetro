import UIKit

extension IndirectPointerCaptureUIView: UIPointerInteractionDelegate {
    func pointerInteraction(
        _: UIPointerInteraction,
        regionFor request: UIPointerRegionRequest,
        defaultRegion _: UIPointerRegion
    ) -> UIPointerRegion? {
        let picture = store.cursorState.shownPictureRect(videoSize: store.videoRenderer.videoSize, in: bounds.size)
        guard showsOwnArrow, picture.contains(request.location) else {
            return nil
        }
        return UIPointerRegion(rect: picture)
    }

    func pointerInteraction(_: UIPointerInteraction, styleFor _: UIPointerRegion) -> UIPointerStyle? {
        .hidden()
    }
}
