import SwiftUI

extension WorkspaceRootView {
    var strengthBesideThePull: Double {
        keyboardPull.map { 1 - 1.6 * ($0.goal == .show ? $0.shownShare : 1 - $0.shownShare) } ?? 1
    }

    var guideCardHeight: CGFloat? {
        guard store.visibleGuideCard != nil else {
            return nil
        }
        return dynamicTypeSize.isAccessibilitySize ? .infinity : SessionPlaces.shortestGuideCard
    }

    @ViewBuilder
    func zoomPill(places: SessionPlaces) -> some View {
        if !isToolFanOpen, places.frame(of: .zoomPill) != nil {
            ZoomPill(store: store, isOverPicture: places.layout.trackpadFrame == nil)
                .gesture(PalmGuard(store: store))
                .opacity(strengthBesideThePull)
                .placed(.zoomPill, in: places)
                .id(places.layout.keyboard?.arrangement)
                .transition(.opacity)
        }
    }
}

private struct ZoomPill: View {
    let store: WorkspaceStore
    let isOverPicture: Bool

    var body: some View {
        ZoomScaleControlView(
            zoomScale: store.cursorState.zoomScale,
            viewportCenter: store.cursorState.activeViewportCenter,
            isOverPicture: isOverPicture,
            onZoomScaleChange: { scale, center in
                guard !store.isPalmOnControls else {
                    return
                }
                store.setZoomScale(scale, centeredAt: center)
            }
        )
        .home(.zoom)
    }
}
