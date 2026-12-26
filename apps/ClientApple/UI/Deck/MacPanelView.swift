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
    var screenHeight = CGFloat.infinity
    let closeThen: (@escaping () -> Void) -> Void

    @ScaledMetric(relativeTo: .caption) private var tileHeight: CGFloat = 68
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .title3) private var symbolHeight: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat = 480
    @State private var endBarHeight: CGFloat = 76
    @State private var messageHeight: CGFloat = 0
    @State private var goesOn = false

    private static let sideInset: CGFloat = 18
    private static let widestTile: CGFloat = 280
    private static let highestEmptyTile: CGFloat = 132
    private static let gapAboveAFullSheet: CGFloat = 10

    static func detents(height: CGFloat, screenHeight: CGFloat) -> Set<PresentationDetent> {
        height > screenHeight - gapAboveAFullSheet ? [.large] : [.height(height), .large]
    }

    private var minTileHeight: CGFloat {
        min(tileHeight, Self.highestEmptyTile)
    }

    var body: some View {
        let facts = store.functionFacts
        let detents = Self.detents(
            height: contentHeight + messageHeight + endBarHeight,
            screenHeight: screenHeight
        )
        ScrollView {
            VStack(spacing: 14) {
                header
                ToolHintCard(store: store, tool: .mac)
                MacChoiceList(store: store) { host in
                    closeThen { Task { await store.switchMac(to: host) } }
                }
                .home(.switchMac)
                BlackScreensCard(store: store)
                switches(facts: facts)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: min(tileWidth, Self.widestTile)), spacing: 10)],
                    spacing: 10
                ) {
                    actionTile(store.sendClipboardAction, facts: facts)
                    fileTile(facts: facts)
                    zoomTile
                    ForEach(store.macToolActions) { actionTile($0, facts: facts) }
                    if let openMacDetails = actions.openMacDetails {
                        tile("Mac Details", systemImage: "info.circle") { openMacDetails() }
                    }
                    tile("Settings", systemImage: "gearshape") { actions.openSettings() }
                }
                blockNotes(facts: facts)
            }
            .padding(.horizontal, Self.sideInset)
            .padding(.top, 18)
            .padding(.bottom, 6)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onMoreBelow { goesOn = $0 }
        .accessibilityIdentifier("workspace.macPanel")
        .scrollsToShownFunction()
        .messagesAtTheBottom(sideInset: Self.sideInset) { messageHeight = $0 }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            endButton
                .padding(.horizontal, Self.sideInset)
                .padding(.vertical, 8)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { endBarHeight = $0 }
                .background { KitBottomEdge(fades: goesOn && messageHeight == 0) }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(detents.count > 1 ? .visible : .hidden)
        .task {
            await store.askForOneResourceSample()
            await store.askForRecentWindows()
        }
        .background(palette.canvas.color)
    }

    private func switches(facts: FunctionFacts) -> some View {
        KitCard {
            ForEach(store.macSwitches) { item in
                FunctionSwitch(
                    item.function,
                    block: item.function.block(facts),
                    isOn: Binding(get: { item.isOn }, set: { _ in change(item) })
                )
            }
        }
    }

    private func change(_ item: VetroAction) {
        if item.closesPanel {
            closeThen { Task { await item.run() } }
        } else {
            Task { await item.run() }
        }
    }

    private func blockNotes(facts: FunctionFacts) -> some View {
        let shown = VetroFunction.notedInThisMac.filter { $0.block(facts) != .fileIsOnItsWay }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(FunctionBlock.notes(on: shown, facts: facts), id: \.self) { note in
                Label {
                    Text(verbatim: note)
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(KitTint.orange.color)
                }
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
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

    private func actionTile(_ action: VetroAction, facts: FunctionFacts) -> some View {
        tile(action.function, block: action.function.block(facts), action: action.run)
    }

    @ViewBuilder
    private func fileTile(facts: FunctionFacts) -> some View {
        switch store.fileTransferMenuMode {
        case .send:
            tile(.sendFile, block: VetroFunction.sendFile.block(facts)) { actions.openFileImporter() }
            tile(.sendPhotos, block: VetroFunction.sendPhotos.block(facts)) { store.openPhotoPicker() }
        case .cancelEnabled, .cancelDisabled:
            tile(
                "Cancel Transfer",
                systemImage: "xmark.circle",
                isEnabled: store.fileTransferMenuMode == .cancelEnabled
            ) {
                await store.cancelTransfer()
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
        .home(.zoom)
    }

    private var endButton: some View {
        Button(role: .destructive) {
            closeThen { Task { await store.disconnect(reason: "user disconnected") } }
        } label: {
            Text(VetroFunction.endSession.title)
                .font(.headline)
                .foregroundStyle(palette.textDestructive.color)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(palette.card.color, in: .rect(cornerRadius: 18, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(VetroFunction.endSession.sentence))
        .accessibilityIdentifier("workspace.disconnectButton")
        .home(.endSession)
    }

    private func tile(
        _ function: VetroFunction,
        block: FunctionBlock?,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        tile(function.title, systemImage: function.glyph.systemImage, isEnabled: block == nil, action: action)
            .accessibilityHint(block.map { Text($0.reason) } ?? Text(function.sentence))
            .home(function)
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
                    .frame(height: symbolHeight)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(isEnabled ? palette.textPrimary.color : palette.textSecondary.color.opacity(0.8))
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: minTileHeight, maxHeight: .infinity)
            .background(palette.card.color, in: .rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(TileButtonStyle())
        .disabled(!isEnabled)
    }
}

private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
