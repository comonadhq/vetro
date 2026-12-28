import SwiftUI

struct WorkspaceVideoRegionView: View {
    let store: WorkspaceStore
    let hostName: String
    let isPrivacyLocked: Bool
    let showsPointer: Bool
    let uncoveredBand: ClosedRange<CGFloat>?
    let buttons: CGRect
    var coveredByControls = false

    private struct PictureView: Equatable {
        let position: CGPoint
        let settledZoomCount: Int
        let band: ClosedRange<CGFloat>?
        let size: CGSize
        let videoSize: CGSize
        let isHeld: Bool
        let anchor: CGPoint?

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
            isHeld: store.isPictureHeld,
            anchor: store.pictureAnchor
        )
    }

    var body: some View {
        GeometryReader { proxy in
            picture
                .onChange(of: pictureView(in: proxy.size), initial: true) { previous, next in
                    guard !next.isHeld else {
                        return
                    }
                    let hasOnlyMoved = appliedView.map { next.hasOnlyMoved(since: $0) } ?? false
                    guard !(previous.isHeld && hasOnlyMoved) || store.isPicturePaused else {
                        return
                    }
                    let followsText = next.anchor != nil && next.anchor != appliedView?.anchor
                    let isAnimated = appliedView != nil && (!hasOnlyMoved || followsText || store.isPicturePaused)
                    appliedView = next
                    store.keepPointer(
                        in: next.band,
                        videoSize: next.videoSize,
                        containerSize: next.size,
                        hasOnlyMoved: hasOnlyMoved,
                        isAnimated: isAnimated && !reduceMotion
                    )
                }
        }
    }

    @ViewBuilder
    private var dropLabel: some View {
        if store.dragLock != .none, store.trackpadEngine.activeTouches.isEmpty {
            GeometryReader { proxy in
                DropLabelView(
                    cue: store.dragLock,
                    pointer: store.cursorState.cursorPoint(in: proxy.size, videoSize: store.videoRenderer.videoSize),
                    size: proxy.size,
                    buttons: buttons
                )
            }
        }
    }

    private var picture: some View {
        let routing = store.screenSetup.routing(on: .picture)
        return VideoDisplaySurfaceView(
            renderer: store.videoRenderer,
            cursorState: store.cursorState,
            showsPointer: showsPointer && (store.pictureMode == nil || store.cursorState.pointerMover != .picture)
                && store.screenSetup.showsPointer(movedBy: store.cursorState.pointerMover)
        )
        .overlay { dropLabel }
        .modifier(DragLockAnnouncer(cue: store.dragLock))
        .overlay {
            if !isPrivacyLocked {
                IndirectPointerCaptureView(
                    store: store,
                    hostName: hostName,
                    isRelativeTrackpadModeActive: routing == .movesPointer,
                    isInputEnabled: store.isEffectiveInputEnabled,
                    hasRenderedFrame: store.videoRenderer.hasRenderedFrame,
                    isPrivacyLocked: false,
                    showsOwnArrow: showsPointer && store.visibleGuideCard == nil,
                    mode: store.pictureMode,
                    coveredByControls: coveredByControls
                )
                HoldRingView(store: store)
                if !store.askTargets.isEmpty {
                    AskTargetFrames(store: store)
                }
            }
        }
    }
}
