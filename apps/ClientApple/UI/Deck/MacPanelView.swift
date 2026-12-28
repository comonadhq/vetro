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

    @ScaledMetric(relativeTo: .caption) private var tileHeight: CGFloat = 62
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .title3) private var symbolHeight: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @State private var contentHeight: CGFloat = 480
    @State private var endBarHeight: CGFloat = 76
    @State private var messageHeight: CGFloat = 0
    @State private var rows: Set<PageRow> = []
    @State private var goesOn = false

    private static let sideInset: CGFloat = 18
    private static let widestTile: CGFloat = 280
    private static let highestEmptyTile: CGFloat = 132
    private static let gapAboveAFullSheet: CGFloat = 10

    static func detents(
        page: CGFloat,
        message: CGFloat,
        endBar: CGFloat,
        screenHeight: CGFloat,
        rows: Set<PageRow>,
        displayScale: CGFloat = 2
    ) -> Set<PresentationDetent> {
        let highest = screenHeight - gapAboveAFullSheet - endBar
        let alone = page > highest ? PageCut.height(upTo: highest, rows: rows) : page
        let aboveMessage = highest - message
        let shown = page > aboveMessage
            ? PageCut.height(upTo: aboveMessage, atLeast: alone - message, rows: rows) : page
        let height = endBar + message + shown
        let cut = (height * displayScale).rounded(.down) / displayScale
        return [.height(shown < page ? cut : height), .large]
    }

    private var minTileHeight: CGFloat {
        min(tileHeight, Self.highestEmptyTile)
    }

    var body: some View {
        let facts = store.functionFacts
        let detents = Self.detents(
            page: contentHeight,
            message: messageHeight,
            endBar: endBarHeight,
            screenHeight: screenHeight,
            rows: rows,
            displayScale: displayScale
        )
        ScrollView {
            VStack(spacing: dynamicTypeSize < .large ? 7 : 10) {
                header
                    .pageRow()
                ToolHintCard(store: store, tool: .mac)
                    .pageRow()
                MacChoiceList(store: store) { host in
                    closeThen { Task { await store.switchMac(to: host) } }
                }
                .home(.switchMac)
                BlackScreensCard(store: store)
                    .pageRow()
                switches(facts: facts)
                tileGroups(facts: facts)
                blockNotes(facts: facts)
            }
            .padding(.horizontal, Self.sideInset)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .onPageRowsChange { rows = $0 }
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
                .padding(.vertical, 6)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { endBarHeight = $0 }
                .background { KitBottomEdge(fades: goesOn && messageHeight == 0) }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .task {
            await store.askForOneResourceSample()
            await store.askForRecentWindows()
        }
        .background(palette.canvas.color)
    }

    private func tileGroups(facts: FunctionFacts) -> some View {
        let tiles = store.macTiles(hasMacDetails: actions.openMacDetails != nil)
        return ForEach(MacTile.Group.allCases, id: \.self) { group in
            let items = tiles.filter { $0.group == group }
            if !items.isEmpty {
                VStack(spacing: dynamicTypeSize < .large ? 4 : 6) {
                    if let title = group.title {
                        KitSectionHeader(title: title)
                    }
                    MacTileGrid(minWidth: min(tileWidth, Self.widestTile)) {
                        ForEach(items, id: \.self) { shown in
                            tile(shown, facts: facts).pageRow()
                        }
                    }
                }
            }
        }
    }

    private func switches(facts: FunctionFacts) -> some View {
        KitCard {
            ForEach(store.macSwitches) { item in
                FunctionSwitch(
                    item.function,
                    block: item.function.block(facts),
                    isOn: Binding(get: { item.isOn }, set: { _ in Task { await item.run() } })
                )
                .pageRow()
            }
        }
    }

    private func blockNotes(facts: FunctionFacts) -> some View {
        let shown = store.notedInThisMac.filter { $0.block(facts) != .fileIsOnItsWay }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(FunctionBlock.notes(on: shown, facts: facts), id: \.self) { note in
                Label {
                    Text(verbatim: note)
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(KitPalette.standard.textCaution.color)
                }
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityElement(children: .combine)
                .pageRow()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private var header: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 10) {
            if !dynamicTypeSize.isAccessibilitySize {
                store.connectedMacGlyph.tile(size: 40)
            }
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
            NotificationsButton(store: store)
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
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

    @ViewBuilder
    private func tile(_ shown: MacTile, facts: FunctionFacts) -> some View {
        switch shown {
        case .sendPhotos:
            tile(VetroAction(.sendPhotos) { store.openPhotoPicker() }, facts: facts)
        case .sendFile:
            fileTile(facts: facts)
        case .zoom:
            zoomTile
        case .macDetails:
            tile("Mac Details", systemImage: "info.circle") { actions.openMacDetails?() }
        case .settings:
            tile("Settings", systemImage: "gearshape") { actions.openSettings() }
        case .sendClipboard, .lockMac, .sleepMac, .trackingSpeed, .gamepad, .pencil, .simulatorFingers, .macResources,
             .freeUpSpace, .removeApp, .macAppUpdate:
            if let action = store.macAction(of: shown) {
                tile(action, facts: facts)
            }
        }
    }

    @ViewBuilder
    private func fileTile(facts: FunctionFacts) -> some View {
        switch store.fileTransferMenuMode {
        case .send:
            tile(VetroAction(.sendFile) { actions.openFileImporter() }, facts: facts)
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

    private func tile(_ action: VetroAction, facts: FunctionFacts) -> some View {
        let function = action.function
        return tile(
            function.title,
            systemImage: function.glyph.systemImage,
            tint: function.glyph.tint,
            compact: function == .lockMac || function == .sleepMac,
            isEnabled: action.isReady(facts),
            isOn: action.isOn,
            action: action.run
        )
        .accessibilityHint(function.block(facts).map { Text($0.reason) } ?? Text(function.sentence))
        .home(function)
    }

    private func tile(
        _ title: LocalizedStringResource,
        systemImage: String,
        tint: KitTint = .gray,
        compact: Bool = false,
        isEnabled: Bool = true,
        isOn: Bool = false,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        let horizontal = compact && !dynamicTypeSize.isAccessibilitySize
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 7))
        return Button {
            closeThen { Task { await action() } }
        } label: {
            layout {
                Image(systemName: systemImage)
                    .font((horizontal ? Font.body : .title3).weight(.semibold))
                    .foregroundStyle(isOn ? .white : isEnabled ? tint.color : palette.textSecondary.color)
                    .frame(height: symbolHeight)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(
                isOn ? .white : isEnabled ? palette.textPrimary.color : palette.textSecondary.color.opacity(0.8)
            )
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: horizontal ? 48 : minTileHeight, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                if isOn {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .accessibilityHidden(true)
                }
            }
            .background(isOn ? KitTint.blue.solid : palette.card.color, in: .rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(TileButtonStyle())
        .disabled(!isEnabled)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
