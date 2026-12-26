import SwiftUI

extension WorkspaceRootView {
    @ViewBuilder
    func speedCard(places: SessionPlaces) -> some View {
        if places.isSpeedCardOpen {
            TrackingSpeedCard(store: store, hasSentence: places.hasSpeedSentence)
                .background(measureRegionFrame { WorkspaceMeasuredFrames(speedCardFrame: $0) })
                .placed(.speedCard, in: places)
                .transition(.opacity)
        }
    }
}
