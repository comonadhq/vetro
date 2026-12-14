import SwiftUI

struct WorkspaceDeckView: View {
    let store: WorkspaceStore
    let pose: DeckPose
    let onOpenInputCheck: () -> Void
    let onOpenConnectionCheck: (() -> Void)?
    let onHideDeck: () -> Void
    var onOpenFileImporter: (() -> Void)?

    var body: some View {
        GeometryReader { proxy in
            let bar = deckBarItems(
                for: DeckContext(
                    pose: pose,
                    width: proxy.size.width,
                    offersSignIn: store.workspaceSignInAction != nil
                )
            )
            let barHeight = DeckMetrics.barHeight(forDeckHeight: proxy.size.height)
            let shortcutHeight = min(36, barHeight)
            VStack(spacing: DeckMetrics.spacing) {
                if bar.edge == .aboveInput {
                    barRow(bar, height: barHeight)
                    if store.isShortcutBarVisible {
                        ShortcutBarView(store: store, height: shortcutHeight)
                    }
                }
                inputPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if bar.edge == .belowInput {
                    if store.isShortcutBarVisible {
                        ShortcutBarView(store: store, height: shortcutHeight)
                    }
                    barRow(bar, height: barHeight)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func barRow(_ bar: DeckBar, height: CGFloat) -> some View {
        TailnetActionScope(
            store: store,
            retryHost: nil,
            onUpgrade: { store.upgradePromptReason = $0 },
            onOpenSignIn: { store.tailnetSignInSheet = $0 },
            content: { perform in
                DeckBarView(
                    bar: bar,
                    store: store,
                    buttonSize: height,
                    onOpenInputCheck: onOpenInputCheck,
                    onOpenConnectionCheck: onOpenConnectionCheck,
                    onHideDeck: onHideDeck,
                    performTailnetAction: perform,
                    onOpenFileImporter: onOpenFileImporter
                )
            }
        )
        .frame(height: height)
    }

    @ViewBuilder
    private var inputPanel: some View {
        switch store.inputMode {
        case .trackpad:
            TrackpadSurfaceView(
                store: store,
                isInputEnabled: store.isEffectiveInputEnabled,
                isPrivacyLocked: store.faceIDLockController.shouldBlockVideoFrames
            )
        case .macKeyboard:
            MacKeyboardView(store: store)
        }
    }
}
