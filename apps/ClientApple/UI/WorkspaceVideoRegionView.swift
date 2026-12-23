import SwiftUI

struct WorkspaceVideoRegionView: View {
    let store: WorkspaceStore
    let hostName: String
    let isPrivacyLocked: Bool
    let uncoveredBand: ClosedRange<CGFloat>?

    private struct PictureView: Equatable {
        let position: CGPoint
        let band: ClosedRange<CGFloat>?
        let size: CGSize
    }

    private func pictureView(in size: CGSize) -> PictureView {
        let followsPointer = store.screenSetup.routing(on: .picture) == .movesPointer
        return PictureView(
            position: store.cursorState.normalizedPosition,
            band: followsPointer || store.screenState.typingView != .idle ? uncoveredBand : nil,
            size: size
        )
    }

    private var isTouched: Bool {
        !store.pictureTouchEngine.activeTouches.isEmpty
    }

    var body: some View {
        GeometryReader { proxy in
            picture
                .onChange(of: pictureView(in: proxy.size), initial: true) { previous, next in
                    guard !isTouched else {
                        return
                    }
                    withAnimation(previous.band == next.band ? nil : .easeOut(duration: 0.25)) {
                        store.cursorState.keepPointer(
                            in: next.band,
                            videoSize: store.videoRenderer.videoSize,
                            containerSize: next.size
                        )
                    }
                }
        }
        .task(id: isTouched) {
            guard !isTouched else {
                store.pictureTouched()
                return
            }
            try? await Task.sleep(for: .seconds(DirectPictureTouchEngine.secondTapMaxIntervalSeconds))
            if !Task.isCancelled {
                store.pictureTouchSettled()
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
