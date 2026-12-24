import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct MacPanelActions {
    let openFileImporter: () -> Void
    let openMacDetails: (() -> Void)?
    let openSettings: () -> Void
}

struct MacPanelView: View {
    let store: WorkspaceStore
    let hostName: String
    let actions: MacPanelActions
    let closeThen: (@escaping () -> Void) -> Void

    @ScaledMetric(relativeTo: .caption) private var tileHeight: CGFloat = 76
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 92
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat = 480
    @State private var endBarHeight: CGFloat = 76

    private static let widestTile: CGFloat = 280
    private static let highestEmptyTile: CGFloat = 132

    private var minTileHeight: CGFloat {
        min(tileHeight, Self.highestEmptyTile)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                ToolHintCard(store: store, tool: .mac)
                switches
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: min(tileWidth, Self.widestTile)), spacing: 10)],
                    spacing: 10
                ) {
                    actionTile(store.sendClipboardAction)
                    fileTile
                    zoomTile
                    ForEach(store.macToolActions) { actionTile($0) }
                }
                links
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 6)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            endButton
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { endBarHeight = $0 }
        }
        .presentationDetents([.height(contentHeight + endBarHeight), .large])
        .presentationDragIndicator(.visible)
        .background(palette.canvas.color)
        .accessibilityIdentifier("workspace.macPanel")
    }

    private var switches: some View {
        KitCard {
            ForEach(store.macSwitches) { item in
                KitSwitchRow(
                    glyph: KitRowGlyph(systemImage: item.action.systemImage, tint: .blue),
                    title: item.action.title,
                    sentence: item.sentence,
                    isOn: Binding(get: { item.action.isOn }, set: { _ in Task { await item.action.run() } })
                )
                .accessibilityIdentifier("workspace.macPanel.\(item.id)")
            }
        }
    }

    private var links: some View {
        let row = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return row {
            if let openMacDetails = actions.openMacDetails {
                link("Mac Details", systemImage: "info.circle", opens: openMacDetails)
            }
            link("Settings", systemImage: "gearshape", opens: actions.openSettings)
        }
    }

    private func link(
        _ title: LocalizedStringResource,
        systemImage: String,
        opens action: @escaping () -> Void
    ) -> some View {
        Button {
            closeThen(action)
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.textAction.color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(palette.card.color, in: .rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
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
            KitBarButton(kind: .close) { closeThen {} }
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

    private func actionTile(_ action: VetroAction) -> some View {
        tile(
            action.title,
            systemImage: action.systemImage,
            isEnabled: action.isEnabled,
            action: action.run
        )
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
        isEnabled: Bool = true,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            closeThen { Task { await action() } }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(palette.textPrimary.color)
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: minTileHeight)
            .background(palette.card.color, in: .rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }
}
