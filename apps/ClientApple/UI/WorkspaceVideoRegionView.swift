import SwiftUI

struct WorkspaceVideoRegionView: View {
    let store: WorkspaceStore
    let hostName: String
    let isPrivacyLocked: Bool
    let uncoveredBand: ClosedRange<CGFloat>?

    private struct PointerView: Equatable {
        let position: CGPoint
        let zoomScale: CGFloat
        let isTouchingPicture: Bool
        let band: ClosedRange<CGFloat>?
        let size: CGSize
    }

    private func pointerView(in size: CGSize) -> PointerView {
        PointerView(
            position: store.cursorState.normalizedPosition,
            zoomScale: store.cursorState.zoomScale,
            isTouchingPicture: !store.pictureTouchEngine.activeTouches.isEmpty,
            band: uncoveredBand,
            size: size
        )
    }

    var body: some View {
        GeometryReader { proxy in
            picture
                .onChange(of: pointerView(in: proxy.size), initial: true) { previous, next in
                    guard !next.isTouchingPicture else {
                        return
                    }
                    let isStep = previous.isTouchingPicture || previous.band != next.band
                    withAnimation(isStep ? .easeOut(duration: 0.25) : nil) {
                        store.cursorState.keepPointer(
                            in: next.band,
                            videoSize: store.videoRenderer.videoSize,
                            containerSize: next.size
                        )
                    }
                }
        }
    }

    private var picture: some View {
        let routing = store.screenSetup.routing(on: .picture)
        return VideoDisplaySurfaceView(
            renderer: store.videoRenderer,
            cursorState: store.cursorState,
            showsPointer: routing == .movesPointer || store.screenSetup.view == .split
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
