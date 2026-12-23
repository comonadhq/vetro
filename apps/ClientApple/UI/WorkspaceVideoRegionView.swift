import SwiftUI

struct WorkspaceVideoRegionView: View {
    let store: WorkspaceStore
    let hostName: String
    let isPrivacyLocked: Bool
    let showsPointer: Bool
    let uncoveredBand: ClosedRange<CGFloat>?

    private struct PictureView: Equatable {
        let position: CGPoint
        let settledZoomCount: Int
        let band: ClosedRange<CGFloat>?
        let size: CGSize
        let videoSize: CGSize
        let isTouched: Bool

        func hasOnlyMoved(since other: Self) -> Bool {
            settledZoomCount == other.settledZoomCount
                && band == other.band
                && size == other.size
                && videoSize == other.videoSize
        }
    }

    @State private var appliedView: PictureView?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func pictureView(in size: CGSize) -> PictureView {
        let followsPointer = store.screenSetup.routing(on: .picture) == .movesPointer
        return PictureView(
            position: store.cursorState.normalizedPosition,
            settledZoomCount: store.cursorState.settledZoomCount,
            band: followsPointer || store.screenState.typingView != .idle ? uncoveredBand : nil,
            size: size,
            videoSize: store.videoRenderer.videoSize,
            isTouched: store.screenState.isPencilNear || !store.pictureTouchEngine.activeTouches.isEmpty
        )
    }

    var body: some View {
        GeometryReader { proxy in
            picture
                .onChange(of: pictureView(in: proxy.size), initial: true) { previous, next in
                    guard !next.isTouched else {
                        return
                    }
                    let hasOnlyMoved = appliedView.map { next.hasOnlyMoved(since: $0) } ?? false
                    guard !(previous.isTouched && hasOnlyMoved) || store.screenState.isPicturePaused else {
                        return
                    }
                    let isAnimated = appliedView != nil && (!hasOnlyMoved || store.isPictureBetweenPlaces)
                    appliedView = next
                    store.movePicture(
                        toLift: store.cursorState.lift(
                            keepingPointerIn: next.band,
                            videoSize: next.videoSize,
                            containerSize: next.size,
                            startsFresh: !hasOnlyMoved
                        ),
                        isAnimated: isAnimated && !reduceMotion
                    )
                }
        }
    }

    private var picture: some View {
        let routing = store.screenSetup.routing(on: .picture)
        return VideoDisplaySurfaceView(
            renderer: store.videoRenderer,
            cursorState: store.cursorState,
            showsPointer: showsPointer
        )
        .overlay {
            if !isPrivacyLocked {
                IndirectPointerCaptureView(
                    store: store,
                    hostName: hostName,
                    isRelativeTrackpadModeActive: routing == .movesPointer,
                    isInputEnabled: store.isEffectiveInputEnabled,
                    hasRenderedFrame: store.videoRenderer.hasRenderedFrame,
                    isPrivacyLocked: false
                )
            }
        }
    }
}
