import SwiftUI

private let palette = KitPalette.standard

struct DeckBarView: View {
    let bar: DeckBar
    let store: WorkspaceStore
    let buttonSize: CGFloat
    let onOpenInputCheck: () -> Void
    let onOpenConnectionCheck: (() -> Void)?
    let onHideDeck: () -> Void
    let performTailnetAction: (TailnetJoinAction) -> Void
    var onOpenFileImporter: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            cluster(bar.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !bar.center.isEmpty {
                Color.clear
                    .frame(width: DeckMetrics.centerGap, height: buttonSize)
                    .accessibilityHidden(true)
                cluster(bar.center)
                Color.clear
                    .frame(width: DeckMetrics.centerGap, height: buttonSize)
                    .accessibilityHidden(true)
            } else {
                Color.clear
                    .frame(width: DeckMetrics.clusterGap, height: buttonSize)
                    .accessibilityHidden(true)
            }
            cluster(bar.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: buttonSize)
    }

    private func cluster(_ items: [DeckBarItem]) -> some View {
        HStack(spacing: DeckMetrics.barSpacing) {
            ForEach(items, id: \.self) { item in
                itemView(item)
            }
        }
    }

    @ViewBuilder
    private func itemView(_ item: DeckBarItem) -> some View {
        switch item {
        case .shortcutSlot:
            EmptyView()
        case let .action(action):
            actionView(action)
        case .more:
            moreMenu
        }
    }

    @ViewBuilder
    private func actionView(_ action: DeckAction) -> some View {
        switch action {
        case .inputSwitch:
            DeckInputSwitch(mode: store.inputMode, height: buttonSize) { store.inputMode = $0 }
        case .zoom:
            DeckZoomButton(store: store, height: buttonSize)
        case .dictation:
            DeckDictationButton(store: store, size: buttonSize)
        case .signIn:
            Button {
                perform(.signIn)
            } label: {
                Label {
                    Text(title(of: .signIn))
                } icon: {
                    Image(systemName: systemImage(of: .signIn))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(maxWidth: DeckMetrics.signInMaxWidth)
                .frame(height: buttonSize)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(KitTint.blue.color).interactive(), in: .capsule)
            .accessibilityIdentifier("workspace.tailnetSignInButton")
        case .displayFocus, .hideDeck, .inputCheck, .connectionCheck:
            Button {
                perform(action)
            } label: {
                Image(systemName: systemImage(of: action))
                    .font(.system(size: buttonSize * 0.4, weight: .semibold))
                    .foregroundStyle(palette.textBarGlyph.color)
                    .frame(width: buttonSize, height: buttonSize)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
            .disabled(action == .connectionCheck && onOpenConnectionCheck == nil)
            .accessibilityLabel(Text(title(of: action)))
            .accessibilityIdentifier(accessibilityID(of: action))
        }
    }

    private var moreMenu: some View {
        DeckMoreMenuButton(
            mode: .split,
            actions: bar.more,
            store: store,
            buttonSize: buttonSize,
            onOpenInputCheck: onOpenInputCheck,
            onOpenConnectionCheck: onOpenConnectionCheck,
            onHideDeck: onHideDeck,
            performTailnetAction: performTailnetAction,
            onOpenFileImporter: onOpenFileImporter
        )
    }

    private var actionHandlers: DeckActionHandlers {
        DeckActionHandlers(
            onOpenInputCheck: onOpenInputCheck,
            onOpenConnectionCheck: onOpenConnectionCheck,
            onHideDeck: onHideDeck,
            performTailnetAction: performTailnetAction
        )
    }

    private func perform(_ action: DeckAction) {
        DeckActionRunner.perform(action, store: store, handlers: actionHandlers)
    }

    private func accessibilityID(of action: DeckAction) -> String {
        switch action {
        case .displayFocus: "workspace.displayFocusButton"
        case .hideDeck: "workspace.hideDeckButton"
        case .inputSwitch, .zoom, .dictation, .inputCheck, .connectionCheck, .signIn:
            "workspace.\(action)"
        }
    }

    private func title(of action: DeckAction) -> LocalizedStringResource {
        DeckActionRunner.title(of: action, store: store)
    }

    private func systemImage(of action: DeckAction) -> String {
        DeckActionRunner.systemImage(of: action, store: store)
    }
}

struct DeckActionHandlers {
    let onOpenInputCheck: () -> Void
    let onOpenConnectionCheck: (() -> Void)?
    let onHideDeck: () -> Void
    let performTailnetAction: (TailnetJoinAction) -> Void
}

enum DeckActionRunner {
    @MainActor
    static func perform(_ action: DeckAction, store: WorkspaceStore, handlers: DeckActionHandlers) {
        switch action {
        case .inputSwitch:
            store.inputMode = store.inputMode == .trackpad ? .macKeyboard : .trackpad
        case .zoom:
            store.setZoomScale(ClientZoomPolicy.nextTapZoomScale(from: store.cursorState.zoomScale), centeredAt: nil)
        case .dictation:
            Task { await store.toggleDictation() }
        case .displayFocus:
            store.displayFocusState.isDisplayFocusSheetPresented = true
        case .hideDeck:
            handlers.onHideDeck()
        case .inputCheck:
            handlers.onOpenInputCheck()
        case .connectionCheck:
            handlers.onOpenConnectionCheck?()
        case .signIn:
            if let signIn = store.workspaceSignInAction {
                handlers.performTailnetAction(signIn)
            }
        }
    }

    @MainActor
    static func title(of action: DeckAction, store: WorkspaceStore) -> LocalizedStringResource {
        switch action {
        case .inputSwitch: "Switch Input"
        case .zoom: "Zoom"
        case .dictation: store.isDictationActive ? "Stop Dictation" : "Start Dictation"
        case .displayFocus: "Display & Focus"
        case .hideDeck: store.inputMode == .macKeyboard ? "Hide Keyboard" : "Hide Trackpad"
        case .inputCheck: "Input Check"
        case .connectionCheck: "Connection Check"
        case .signIn: store.workspaceSignInAction?.title ?? "Sign In"
        }
    }

    @MainActor
    static func systemImage(of action: DeckAction, store: WorkspaceStore) -> String {
        switch action {
        case .inputSwitch: "rectangle.and.hand.point.up.left"
        case .zoom: "plus.magnifyingglass"
        case .dictation: store.isDictationActive ? "mic.fill" : "mic"
        case .displayFocus: store.focusedWindowInfo != nil ? "macwindow" : "display.2"
        case .hideDeck: store.inputMode == .macKeyboard
            ? "keyboard.chevron.compact.down"
            : "arrow.up.left.and.arrow.down.right"
        case .inputCheck: "checkmark.shield"
        case .connectionCheck: "antenna.radiowaves.left.and.right"
        case .signIn: "point.3.connected.trianglepath.dotted"
        }
    }
}

private struct DeckZoomButton: View {
    let store: WorkspaceStore
    let height: CGFloat

    var body: some View {
        ZoomScaleControlView(
            zoomScale: store.cursorState.zoomScale,
            viewportCenter: store.cursorState.activeViewportCenter,
            height: height,
            onZoomScaleChange: { store.setZoomScale($0, centeredAt: $1) }
        )
    }
}

private struct DeckDictationButton: View {
    let store: WorkspaceStore
    let size: CGFloat

    var body: some View {
        let isActive = store.isDictationActive
        Button {
            Task { await store.toggleDictation() }
        } label: {
            Image(systemName: isActive ? "mic.fill" : "mic")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : palette.textBarGlyph.color)
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(
            .regular.tint(isActive ? KitTint.blue.color : palette.barButton.color).interactive(),
            in: .circle
        )
        .disabled(!store.isEffectiveInputEnabled && !isActive)
        .accessibilityLabel(isActive ? "Stop Dictation" : "Start Dictation")
        .accessibilityValue(isActive ? "On" : "Off")
        .accessibilityHint(
            Text(WorkspaceAccessibilityCopy.dictationHint(
                isInputEnabled: store.isEffectiveInputEnabled,
                isActive: isActive
            ))
        )
        .accessibilityIdentifier("workspace.deckDictationButton")
    }
}

private struct DeckInputSwitch: View {
    let mode: WorkspaceInputSurfaceMode
    let height: CGFloat
    let onSelect: (WorkspaceInputSurfaceMode) -> Void

    private var segmentSize: CGSize {
        DeckMetrics.inputSwitchSegmentSize(forBarHeight: height)
    }

    var body: some View {
        HStack(spacing: DeckMetrics.inputSwitchSegmentSpacing) {
            segment(.trackpad, systemImage: "rectangle.and.hand.point.up.left")
            segment(.macKeyboard, systemImage: "keyboard")
        }
        .padding(DeckMetrics.inputSwitchInset)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Input")
        .accessibilityValue(Text(mode.localizedTitle))
        .accessibilityHint("Switches between Trackpad and Mac Keyboard")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onSelect(mode == .trackpad ? .macKeyboard : .trackpad)
        }
        .accessibilityIdentifier("workspace.inputSwitch")
    }

    private func segment(_ target: WorkspaceInputSurfaceMode, systemImage: String) -> some View {
        let isSelected = mode == target
        return Button {
            onSelect(target)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: segmentSize.height * 0.45, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : palette.textBarGlyph.color)
                .frame(width: segmentSize.width, height: segmentSize.height)
                .background(isSelected ? KitTint.blue.color : Color.clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
