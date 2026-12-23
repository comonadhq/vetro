import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct MacPanelActions {
    let openFileImporter: () -> Void
    let openInputCheck: () -> Void
    let openConnectionCheck: (() -> Void)?
    let openReadOnlyOptions: () -> Void
    let performTailnetAction: (TailnetJoinAction) -> Void
}

struct MacPanelView: View {
    let store: WorkspaceStore
    let hostName: String
    let isReadOnlyMac: Bool
    let actions: MacPanelActions
    let closeThen: (@escaping () -> Void) -> Void

    @ScaledMetric(relativeTo: .caption) private var tileHeight: CGFloat = 76
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 92
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat = 480

    private static let widestTile: CGFloat = 280
    private static let highestEmptyTile: CGFloat = 132

    private var minTileHeight: CGFloat {
        min(tileHeight, Self.highestEmptyTile)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: min(tileWidth, Self.widestTile)), spacing: 10)],
                    spacing: 10
                ) {
                    soundTile
                    clipboardTile
                    clipboardSyncTile
                    fileTile
                    zoomTile
                    shortcutTile
                    tile("Mac Resources", systemImage: "gauge.with.dots.needle.33percent") {
                        await store.openResourceSheet()
                    }
                    if store.canControlHostCare {
                        tile("Clear Caches", systemImage: "trash") { _ = await store.openCleanupSheet() }
                        tile("Remove App", systemImage: "app.badge.checkmark") { _ = await store.openRemoveAppSheet() }
                    }
                    if store.supportsHostRemoteUpdate {
                        tile("Mac App Update", systemImage: "arrow.down.circle") { await store.openHostUpdateSheet() }
                    }
                    if store.canControlHostPower {
                        tile("Lock Mac", systemImage: "lock") { _ = await store.requestLockMac() }
                        tile("Sleep Mac", systemImage: "moon.zzz") { store.presentSleepConfirmation() }
                    }
                    helpTile
                }
                endButton
            }
            .padding(18)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(contentHeight), .large])
        .presentationDragIndicator(.visible)
        .background(palette.canvas.color)
        .accessibilityIdentifier("workspace.macPanel")
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: hostName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                Text(connectionLine)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            Spacer(minLength: 8)
            if isReadOnlyMac {
                Button {
                    perform(actions.openReadOnlyOptions)
                } label: {
                    Text("Read-Only")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workspace.readOnlyBadgeButton")
            }
            KitBarButton(kind: .close) { closeThen {} }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .accessibilityElement(children: .contain)
    }

    private var connectionLine: LocalizedStringResource {
        if let reason = store.inputBlockReason {
            return reason.title
        }
        return switch store.activeTransportRoute {
        case .localNetwork: "Connected on this network"
        case .tailnet: "Connected with Tailscale"
        case .cloudflareNamedTunnel: "Connected with Cloudflare"
        case .cloudflareQuickTunnel: "Connected with a Quick Tunnel"
        case nil: "Connected"
        }
    }

    private var soundTile: some View {
        let isOn = store.isAudioEnabled
        return tile(
            isOn ? "Mute Mac Audio" : "Play Mac Audio",
            systemImage: isOn ? "speaker.wave.2.fill" : "speaker.slash",
            isOn: isOn,
            closesPanel: false
        ) {
            await store.setAudioEnabled(!isOn)
        }
    }

    private var clipboardTile: some View {
        tile("Send Clipboard", systemImage: "doc.on.clipboard", isEnabled: store.isEffectiveInputEnabled) {
            await store.pushClipboardToHost()
        }
    }

    private var clipboardSyncTile: some View {
        let isOn = store.isClipboardSyncEnabled
        return tile(
            "Clipboard Sync",
            systemImage: "arrow.triangle.2.circlepath",
            isOn: isOn,
            isChecked: isOn,
            closesPanel: false
        ) {
            await store.setClipboardSyncEnabled(!isOn)
        }
    }

    @ViewBuilder
    private var fileTile: some View {
        switch store.fileTransferMenuMode {
        case .send:
            tile("Send File", systemImage: "arrow.up.doc", isEnabled: store.isEffectiveInputEnabled) {
                actions.openFileImporter()
            }
        case .cancelEnabled, .cancelDisabled:
            tile(
                "Cancel Transfer",
                systemImage: "xmark.circle",
                isEnabled: store.fileTransferMenuMode == .cancelEnabled
            ) {
                await store.cancelActiveFileTransfer()
            }
        }
    }

    private var zoomTile: some View {
        ZoomScaleControlView(
            zoomScale: store.cursorState.zoomScale,
            viewportCenter: store.cursorState.activeViewportCenter,
            minHeight: minTileHeight,
            onZoomScaleChange: { store.setZoomScale($0, centeredAt: $1) }
        )
    }

    private var shortcutTile: some View {
        tile(
            "Shortcut Bar",
            systemImage: "command",
            isOn: store.isShortcutBarVisible,
            isChecked: store.isShortcutBarVisible,
            closesPanel: false
        ) {
            store.toggleShortcutBar()
        }
    }

    private var helpTile: some View {
        Menu {
            Button("Touch Gestures", systemImage: "hand.draw") { perform(store.openGestureList) }
            Button("Customize Toolbar", systemImage: "slider.horizontal.3") { perform(store.openToolbarEditor) }
            Button("Input Check", systemImage: "checkmark.shield") { perform(actions.openInputCheck) }
            if let openConnectionCheck = actions.openConnectionCheck {
                Button("Connection Check", systemImage: "antenna.radiowaves.left.and.right") {
                    perform(openConnectionCheck)
                }
            }
            if let signIn = store.workspaceSignInAction {
                Button {
                    perform { actions.performTailnetAction(signIn) }
                } label: {
                    Label {
                        Text(signIn.title)
                    } icon: {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                    }
                }
            }
        } label: {
            tileLabel("Help and Checks", systemImage: "questionmark.circle", isOn: false)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workspace.macPanel.help")
    }

    private var endButton: some View {
        Button(role: .destructive) {
            closeThen { Task { await store.disconnect(reason: "user disconnected") } }
        } label: {
            Text("End Session")
                .font(.headline)
                .foregroundStyle(palette.textDestructive.color)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(palette.card.color, in: .rect(cornerRadius: 18, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Ends the active Session")
        .accessibilityIdentifier("workspace.disconnectButton")
    }

    private func tile(
        _ title: LocalizedStringResource,
        systemImage: String,
        isOn: Bool = false,
        isChecked: Bool = false,
        isEnabled: Bool = true,
        closesPanel: Bool = true,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            if closesPanel {
                closeThen { Task { await action() } }
            } else {
                Task { await action() }
            }
        } label: {
            tileLabel(title, systemImage: systemImage, isOn: isOn)
                .overlay(alignment: .topTrailing) {
                    if isChecked {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func tileLabel(_ title: LocalizedStringResource, systemImage: String, isOn: Bool) -> some View {
        VStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(isOn ? .white : palette.textPrimary.color)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isOn ? .white : palette.textPrimary.color)
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.85)
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: minTileHeight)
        .background(
            isOn ? KitTint.blue.color : palette.card.color,
            in: .rect(cornerRadius: 18, style: .continuous)
        )
        .contentShape(.rect)
    }

    private func perform(_ action: @escaping () -> Void) {
        closeThen(action)
    }
}
