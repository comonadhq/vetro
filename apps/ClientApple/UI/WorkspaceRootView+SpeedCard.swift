import SwiftUI

extension WorkspaceRootView {
    @ViewBuilder
    func speedCard(layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> some View {
        if store.screenState.isSpeedCardOpen {
            let hasSentence = layout.trackpadFrame == nil && store.screenSetup.model == .touch
            TrackingSpeedCard(store: store, hasSentence: hasSentence)
                .background(measureRegionFrame { WorkspaceMeasuredFrames(speedCardFrame: $0) })
                .placed(in: SpeedCardPlace.frame(
                    in: layout,
                    snapshot: snapshot,
                    buttonCenter: FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot),
                    hasSentence: hasSentence
                ))
                .transition(.opacity)
        }
    }
}
