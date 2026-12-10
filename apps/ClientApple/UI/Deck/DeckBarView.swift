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
            Color.clear
                .frame(width: DeckMetrics.clusterGap, height: buttonSize)
                .accessibilityHidden(true)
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
            ZoomScaleControlView(
                zoomScale: store.cursorState.zoomScale,
                viewportCenter: store.cursorState.activeViewportCenter,
                height: buttonSize,
                onZoomScaleChange: { store.setZoomScale($0, centeredAt: $1) }
            )
        case .signIn:
            Button {
                perform(.signIn)
            } label: {
                Label(title(of: .signIn), systemImage: systemImage(of: .signIn))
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
        case .displayFocus, .hideDeck, .inputCheck, .connectionCheck, .disconnect:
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
            .accessibilityLabel(title(of: action))
            .accessibilityIdentifier(accessibilityID(of: action))
        }
    }

    private var moreMenu: some View {
        DeckMoreMenuButton(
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
        case .inputSwitch, .zoom, .inputCheck, .connectionCheck, .signIn, .disconnect:
            "workspace.\(action)"
        }
    }

    private func title(of action: DeckAction) -> String {
        DeckActionRunner.title(of: action, store: store)
    }

    private func systemImage(of action: DeckAction) -> String {
        DeckActionRunner.systemImage(of: action, store: store)
    }
}

struct DeckMoreMenuButton: View {
    let actions: [DeckAction]
    let store: WorkspaceStore
    let buttonSize: CGFloat
    let onOpenInputCheck: () -> Void
    let onOpenConnectionCheck: (() -> Void)?
    let onHideDeck: () -> Void
    let performTailnetAction: (TailnetJoinAction) -> Void
    var onOpenFileImporter: (() -> Void)?

    var body: some View {
        Menu {
            Section {
                ForEach(actions.filter { $0 != .disconnect }, id: \.self) { action in
                    menuButton(action)
                }
            }
            Section {
                Button {
                    store.openGestureList()
                } label: {
                    Label("Touch Gestures", systemImage: "hand.draw")
                }
                Button {
                    store.openToolbarEditor()
                } label: {
                    Label("Customize Toolbar", systemImage: "slider.horizontal.3")
                }
                Button {
                    store.toggleShortcutBar()
                } label: {
                    Label(
                        store.isShortcutBarVisible ? "Hide Shortcut Bar" : "Show Shortcut Bar",
                        systemImage: "command.square"
                    )
                }
                Button {
                    Task { await store.toggleDictation() }
                } label: {
                    Label(
                        store.isDictationActive ? "Stop Dictation" : "Start Dictation",
                        systemImage: store.isDictationActive ? "mic.slash" : "mic"
                    )
                }
                .disabled(!store.isEffectiveInputEnabled && !store.isDictationActive)
                Button {
                    Task { await store.pushClipboardToHost() }
                } label: {
                    Label("Send Clipboard to Mac", systemImage: "doc.on.clipboard")
                }
                .disabled(!store.isEffectiveInputEnabled)
                Button {
                    Task { await store.setClipboardSyncEnabled(!store.isClipboardSyncEnabled) }
                } label: {
                    Label(
                        store.isClipboardSyncEnabled ? "Disable Clipboard Sync" : "Enable Clipboard Sync",
                        systemImage: store.isClipboardSyncEnabled ? "clipboard.fill" : "clipboard"
                    )
                }
                Button {
                    Task { await store.setAudioEnabled(!store.isAudioEnabled) }
                } label: {
                    Label(
                        store.isAudioEnabled ? "Mute Mac Audio" : "Play Mac Audio",
                        systemImage: store.isAudioEnabled ? "speaker.slash" : "speaker.wave.2"
                    )
                }
                switch store.fileTransferMenuMode {
                case .cancelEnabled, .cancelDisabled:
                    Button(role: .destructive) {
                        Task { await store.cancelActiveFileTransfer() }
                    } label: {
                        Label("Cancel File Transfer", systemImage: "xmark.circle")
                    }
                    .disabled(store.fileTransferMenuMode == .cancelDisabled)
                case .send:
                    if let onOpenFileImporter {
                        Button {
                            onOpenFileImporter()
                        } label: {
                            Label("Send File to Mac…", systemImage: "arrow.up.doc")
                        }
                        .disabled(!store.isEffectiveInputEnabled)
                    }
                }
            }
            Section("Mac") {
                Button {
                    Task { await store.openResourceSheet() }
                } label: {
                    Label("Mac Resources", systemImage: "gauge.with.dots.needle.33percent")
                }
                if store.canControlHostPower {
                    Button {
                        Task { await store.requestLockMac() }
                    } label: {
                        Label("Lock Mac", systemImage: "lock")
                    }
                    Button(role: .destructive) {
                        store.presentSleepConfirmation()
                    } label: {
                        Label("Sleep Mac…", systemImage: "moon.zzz")
                    }
                }
                if store.canControlHostCare {
                    Button {
                        Task { await store.openCleanupSheet() }
                    } label: {
                        Label("Clear Caches…", systemImage: "trash")
                    }
                    Button {
                        Task { await store.openRemoveAppSheet() }
                    } label: {
                        Label("Remove App…", systemImage: "app.badge.checkmark")
                    }
                }
            }
            if actions.contains(.disconnect) {
                Section {
                    menuButton(.disconnect)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: buttonSize * 0.4, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(.circle)
        }
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel("More")
        .accessibilityIdentifier("workspace.moreButton")
    }

    private func menuButton(_ action: DeckAction) -> some View {
        Button(role: action == .disconnect ? .destructive : nil) {
            DeckActionRunner.perform(
                action,
                store: store,
                handlers: DeckActionHandlers(
                    onOpenInputCheck: onOpenInputCheck,
                    onOpenConnectionCheck: onOpenConnectionCheck,
                    onHideDeck: onHideDeck,
                    performTailnetAction: performTailnetAction
                )
            )
        } label: {
            Label(
                DeckActionRunner.title(of: action, store: store),
                systemImage: DeckActionRunner.systemImage(of: action, store: store)
            )
        }
        .disabled(action == .connectionCheck && onOpenConnectionCheck == nil)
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
        case .disconnect:
            Task { await store.disconnect(reason: "user disconnected") }
        }
    }

    @MainActor
    static func title(of action: DeckAction, store: WorkspaceStore) -> String {
        switch action {
        case .inputSwitch: "Switch Input"
        case .zoom: "Zoom"
        case .displayFocus: "Display & Focus"
        case .hideDeck: store.inputMode == .macKeyboard ? "Hide Keyboard" : "Hide Trackpad"
        case .inputCheck: "Input Check"
        case .connectionCheck: "Connection Check"
        case .signIn: store.workspaceSignInAction?.title ?? "Sign In"
        case .disconnect: "Disconnect"
        }
    }

    @MainActor
    static func systemImage(of action: DeckAction, store: WorkspaceStore) -> String {
        switch action {
        case .inputSwitch: "rectangle.and.hand.point.up.left"
        case .zoom: "plus.magnifyingglass"
        case .displayFocus: store.focusedWindowInfo != nil ? "macwindow" : "display.2"
        case .hideDeck: store.inputMode == .macKeyboard
            ? "keyboard.chevron.compact.down"
            : "arrow.up.left.and.arrow.down.right"
        case .inputCheck: "checkmark.shield"
        case .connectionCheck: "antenna.radiowaves.left.and.right"
        case .signIn: "point.3.connected.trianglepath.dotted"
        case .disconnect: "xmark.circle"
        }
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
        .accessibilityValue(mode.rawValue)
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
