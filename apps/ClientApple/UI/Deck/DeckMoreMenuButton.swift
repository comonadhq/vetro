import SwiftUI

private let palette = KitPalette.standard

struct DeckMoreMenuSnapshot: Equatable, Sendable {
    let layout: WorkspaceMoreMenuLayout
    let isAudioEnabled: Bool
    let isShortcutBarVisible: Bool
    let isDictationActive: Bool
    let isClipboardSyncEnabled: Bool
    let isEffectiveInputEnabled: Bool
    let fileTransferMenuMode: ClientFileTransferMenuMode
    let isFocusedWindowActive: Bool
    let inputMode: WorkspaceInputSurfaceMode
    let signInTitle: LocalizedStringResource?

    @MainActor
    init(
        store: WorkspaceStore,
        mode: WorkspaceMoreMenuMode,
        actions: [DeckAction],
        hasFileImporter: Bool
    ) {
        let fileTransferMode = store.fileTransferMenuMode
        let layout = WorkspaceMoreMenuLayout.build(
            for: WorkspaceMoreMenuContext(
                mode: mode,
                overflowActions: actions,
                hasFileImporter: hasFileImporter,
                fileTransferMode: fileTransferMode,
                canControlHostPower: mode == .fullScreen ? store.canControlHostPower : false,
                canControlHostCare: mode == .fullScreen ? store.canControlHostCare : false,
                supportsHostRemoteUpdate: mode == .fullScreen ? store.supportsHostRemoteUpdate : false
            )
        )
        self.layout = layout
        isAudioEnabled = store.isAudioEnabled
        isShortcutBarVisible = layout.quickTools.contains(.shortcutBar) ? store.isShortcutBarVisible : false
        let includesDictation = layout.overflowBarActions.contains(.dictation) || layout.quickTools.contains(.dictation)
        isDictationActive = includesDictation ? store.isDictationActive : false
        isClipboardSyncEnabled = store.isClipboardSyncEnabled
        isEffectiveInputEnabled = store.isEffectiveInputEnabled
        fileTransferMenuMode = fileTransferMode
        isFocusedWindowActive = layout.overflowBarActions.contains(.displayFocus)
            ? store.focusedWindowInfo != nil
            : false
        inputMode = layout.overflowBarActions.contains(.hideDeck) ? store.inputMode : .trackpad
        signInTitle = layout.diagnosticsItems.contains(.signIn) ? store.workspaceSignInAction?.title : nil
    }
}

struct DeckMoreMenuButton: View {
    var mode: WorkspaceMoreMenuMode = .split
    let actions: [DeckAction]
    let store: WorkspaceStore
    let buttonSize: CGFloat
    let onOpenInputCheck: () -> Void
    let onOpenConnectionCheck: (() -> Void)?
    let onHideDeck: () -> Void
    let performTailnetAction: (TailnetJoinAction) -> Void
    var onOpenFileImporter: (() -> Void)?

    var body: some View {
        let snapshot = DeckMoreMenuSnapshot(
            store: store,
            mode: mode,
            actions: actions,
            hasFileImporter: onOpenFileImporter != nil
        )
        Menu {
            if !snapshot.layout.overflowBarActions.isEmpty {
                Section {
                    ForEach(snapshot.layout.overflowBarActions, id: \.self) { action in
                        menuButton(action, snapshot: snapshot)
                    }
                }
            }
            Section {
                ForEach(snapshot.layout.quickTools, id: \.self) { tool in
                    quickToolRow(tool, snapshot: snapshot)
                }
            }
            Section {
                if !snapshot.layout.macItems.isEmpty {
                    Menu {
                        WorkspaceMacMenuContent(store: store)
                    } label: {
                        Label("Mac", systemImage: "desktopcomputer")
                    }
                }
                if !snapshot.layout.diagnosticsItems.isEmpty {
                    Menu {
                        ForEach(snapshot.layout.diagnosticsItems, id: \.self) { item in
                            diagnosticsRow(item, snapshot: snapshot)
                        }
                    } label: {
                        Label("Input & Diagnostics", systemImage: "slider.horizontal.3")
                    }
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
        .accessibilityHint("Opens audio, shortcuts, clipboard, and diagnostics")
        .accessibilityIdentifier("workspace.moreButton")
    }

    @ViewBuilder
    private func quickToolRow(_ tool: WorkspaceMoreQuickTool, snapshot: DeckMoreMenuSnapshot) -> some View {
        switch tool {
        case .audio:
            Button {
                Task { await store.setAudioEnabled(!snapshot.isAudioEnabled) }
            } label: {
                Label(
                    snapshot.isAudioEnabled ? "Mute Mac Audio" : "Play Mac Audio",
                    systemImage: snapshot.isAudioEnabled ? "speaker.slash" : "speaker.wave.2"
                )
            }
        case .shortcutBar:
            Button {
                store.toggleShortcutBar()
            } label: {
                Label(
                    snapshot.isShortcutBarVisible ? "Hide Shortcut Bar" : "Show Shortcut Bar",
                    systemImage: "command.square"
                )
            }
        case .dictation:
            menuButton(.dictation, snapshot: snapshot)
        case .sendClipboard:
            Button {
                Task { await store.pushClipboardToHost() }
            } label: {
                Label("Send Clipboard to Mac", systemImage: "doc.on.clipboard")
            }
            .disabled(!snapshot.isEffectiveInputEnabled)
            .accessibilityHint(
                WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: snapshot.isEffectiveInputEnabled)
                    .map { Text($0) } ?? Text("")
            )
        case .clipboardSync:
            Button {
                Task { await store.setClipboardSyncEnabled(!snapshot.isClipboardSyncEnabled) }
            } label: {
                Label(
                    snapshot.isClipboardSyncEnabled ? "Disable Clipboard Sync" : "Enable Clipboard Sync",
                    systemImage: snapshot.isClipboardSyncEnabled ? "clipboard.fill" : "clipboard"
                )
            }
        case .fileTransfer:
            fileTransferRow(snapshot: snapshot)
        }
    }

    @ViewBuilder
    private func fileTransferRow(snapshot: DeckMoreMenuSnapshot) -> some View {
        switch snapshot.fileTransferMenuMode {
        case .cancelEnabled, .cancelDisabled:
            Button(role: .destructive) {
                Task { await store.cancelActiveFileTransfer() }
            } label: {
                Label("Cancel File Transfer", systemImage: "xmark.circle")
            }
            .disabled(snapshot.fileTransferMenuMode == .cancelDisabled)
        case .send:
            if let onOpenFileImporter {
                Button {
                    onOpenFileImporter()
                } label: {
                    Label("Send File to Mac…", systemImage: "arrow.up.doc")
                }
                .disabled(!snapshot.isEffectiveInputEnabled)
                .accessibilityHint(
                    WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: snapshot.isEffectiveInputEnabled)
                        .map { Text($0) } ?? Text("")
                )
            }
        }
    }

    @ViewBuilder
    private func diagnosticsRow(_ item: WorkspaceMoreDiagnosticsItem, snapshot: DeckMoreMenuSnapshot) -> some View {
        switch item {
        case .touchGestures:
            Button {
                store.openGestureList()
            } label: {
                Label("Touch Gestures", systemImage: "hand.draw")
            }
        case .customizeToolbar:
            Button {
                store.openToolbarEditor()
            } label: {
                Label("Customize Toolbar", systemImage: "slider.horizontal.3")
            }
        case .inputCheck:
            menuButton(.inputCheck, snapshot: snapshot)
        case .connectionCheck:
            menuButton(.connectionCheck, snapshot: snapshot)
        case .signIn:
            menuButton(.signIn, snapshot: snapshot)
        }
    }

    private func menuButton(_ action: DeckAction, snapshot: DeckMoreMenuSnapshot) -> some View {
        Button {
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
            Label {
                Text(menuTitle(of: action, snapshot: snapshot))
            } icon: {
                Image(systemName: menuSystemImage(of: action, snapshot: snapshot))
            }
        }
        .disabled(isActionDisabled(action, snapshot: snapshot))
        .accessibilityHint(
            action == .dictation
                ? Text(WorkspaceAccessibilityCopy.dictationHint(
                    isInputEnabled: snapshot.isEffectiveInputEnabled,
                    isActive: snapshot.isDictationActive
                ))
                : Text("")
        )
    }

    private func menuTitle(of action: DeckAction, snapshot: DeckMoreMenuSnapshot) -> LocalizedStringResource {
        switch action {
        case .inputSwitch: "Switch Input"
        case .zoom: "Zoom"
        case .dictation: snapshot.isDictationActive ? "Stop Dictation" : "Start Dictation"
        case .displayFocus: "Display & Focus"
        case .hideDeck: snapshot.inputMode == .macKeyboard ? "Hide Keyboard" : "Hide Trackpad"
        case .inputCheck: "Input Check"
        case .connectionCheck: "Connection Check"
        case .signIn: snapshot.signInTitle ?? "Sign In"
        }
    }

    private func menuSystemImage(of action: DeckAction, snapshot: DeckMoreMenuSnapshot) -> String {
        switch action {
        case .inputSwitch: "rectangle.and.hand.point.up.left"
        case .zoom: "plus.magnifyingglass"
        case .dictation: snapshot.isDictationActive ? "mic.fill" : "mic"
        case .displayFocus: snapshot.isFocusedWindowActive ? "macwindow" : "display.2"
        case .hideDeck: snapshot.inputMode == .macKeyboard
            ? "keyboard.chevron.compact.down"
            : "arrow.up.left.and.arrow.down.right"
        case .inputCheck: "checkmark.shield"
        case .connectionCheck: "antenna.radiowaves.left.and.right"
        case .signIn: "point.3.connected.trianglepath.dotted"
        }
    }

    private func isActionDisabled(_ action: DeckAction, snapshot: DeckMoreMenuSnapshot) -> Bool {
        switch action {
        case .connectionCheck:
            onOpenConnectionCheck == nil
        case .dictation:
            !snapshot.isEffectiveInputEnabled && !snapshot.isDictationActive
        case .inputSwitch, .zoom, .displayFocus, .hideDeck, .inputCheck, .signIn:
            false
        }
    }
}
