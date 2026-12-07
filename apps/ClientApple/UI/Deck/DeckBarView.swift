import SwiftUI

private let palette = KitPalette.standard

struct DeckToggleAction {
    let title: String
    let systemImage: String
    let perform: @MainActor () -> Void
}

struct DeckBarView: View {
    let bar: DeckBar
    let store: WorkspaceStore
    let buttonSize: CGFloat
    let onOpenInputCheck: () -> Void
    let onOpenConnectionCheck: (() -> Void)?
    let performTailnetAction: (TailnetJoinAction) -> Void
    var deckToggle: DeckToggleAction?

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
        case .displayFocus, .inputCheck, .connectionCheck, .disconnect:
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
            .accessibilityIdentifier(action == .displayFocus ? "workspace.displayFocusButton" : "workspace.\(action)")
        }
    }

    private var moreMenu: some View {
        DeckMoreMenuButton(
            actions: bar.more,
            store: store,
            buttonSize: buttonSize,
            onOpenInputCheck: onOpenInputCheck,
            onOpenConnectionCheck: onOpenConnectionCheck,
            performTailnetAction: performTailnetAction,
            deckToggle: deckToggle
        )
    }

    private func perform(_ action: DeckAction) {
        DeckActionRunner.perform(
            action,
            store: store,
            onOpenInputCheck: onOpenInputCheck,
            onOpenConnectionCheck: onOpenConnectionCheck,
            performTailnetAction: performTailnetAction
        )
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
    let performTailnetAction: (TailnetJoinAction) -> Void
    var deckToggle: DeckToggleAction?

    var body: some View {
        Menu {
            Section {
                if let deckToggle {
                    Button {
                        deckToggle.perform()
                    } label: {
                        Label(deckToggle.title, systemImage: deckToggle.systemImage)
                    }
                }
                ForEach(actions.filter { $0 != .disconnect }, id: \.self) { action in
                    menuButton(action)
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
                onOpenInputCheck: onOpenInputCheck,
                onOpenConnectionCheck: onOpenConnectionCheck,
                performTailnetAction: performTailnetAction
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

enum DeckActionRunner {
    @MainActor
    static func perform(
        _ action: DeckAction,
        store: WorkspaceStore,
        onOpenInputCheck: () -> Void,
        onOpenConnectionCheck: (() -> Void)?,
        performTailnetAction: (TailnetJoinAction) -> Void
    ) {
        switch action {
        case .inputSwitch:
            store.inputMode = store.inputMode == .trackpad ? .macKeyboard : .trackpad
        case .zoom:
            store.setZoomScale(ClientZoomPolicy.nextTapZoomScale(from: store.cursorState.zoomScale), centeredAt: nil)
        case .displayFocus:
            store.displayFocusState.isDisplayFocusSheetPresented = true
        case .inputCheck:
            onOpenInputCheck()
        case .connectionCheck:
            onOpenConnectionCheck?()
        case .signIn:
            if let signIn = store.workspaceSignInAction {
                performTailnetAction(signIn)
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
