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
    let screenHeight: CGFloat
    let closeThen: (@escaping () -> Void) -> Void

    @ScaledMetric(relativeTo: .caption) private var tileHeight: CGFloat = 62
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .title3) private var symbolHeight: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @State private var contentHeight: CGFloat = 480
    @State private var messageHeight: CGFloat = 0
    @State private var rows: Set<PageRow> = []
    @State private var goesOn = false
    @State private var isCareOpen: Bool

    private static let sideInset: CGFloat = 18
    private static let widestTile: CGFloat = 280
    private static let highestEmptyTile: CGFloat = 132
    private static let gapAboveAFullSheet: CGFloat = 10

    init(
        store: WorkspaceStore,
        hostName: String,
        actions: MacPanelActions,
        screenHeight: CGFloat = .infinity,
        closeThen: @escaping (@escaping () -> Void) -> Void
    ) {
        self.store = store
        self.hostName = hostName
        self.actions = actions
        self.screenHeight = screenHeight
        self.closeThen = closeThen
        _isCareOpen = State(initialValue: store.shownFunction.map(VetroFunction.care.contains) ?? false)
    }

    static func detents(
        page: CGFloat,
        message: CGFloat,
        screenHeight: CGFloat,
        rows: Set<PageRow>,
        displayScale: CGFloat = 2
    ) -> Set<PresentationDetent> {
        let highest = screenHeight - gapAboveAFullSheet
        let alone = page > highest ? PageCut.height(upTo: highest, rows: rows) : page
        let aboveMessage = highest - message
        let shown = page > aboveMessage
            ? PageCut.height(upTo: aboveMessage, atLeast: alone - message, rows: rows) : page
        let height = message + shown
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
            screenHeight: screenHeight,
            rows: rows,
            displayScale: displayScale
        )
        ScrollView {
            Group {
                if isCareOpen {
                    carePage(facts: facts)
                } else {
                    page(facts: facts)
                }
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: 0)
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

    private func page(facts: FunctionFacts) -> some View {
        VStack(spacing: 8) {
            header
                .pageRow()
            ToolHintCard(store: store, tool: .mac)
                .pageRow()
            MacChoiceList(store: store, isOpen: store.shownFunction == .switchMac) { host in
                closeThen { Task { await store.switchMac(to: host) } }
            }
            .home(.switchMac)
            BlackScreensCard(store: store)
                .pageRow()
            switches(facts: facts)
            tileGroups(facts: facts)
            blockNotes(facts: facts)
        }
    }

    private func carePage(facts: FunctionFacts) -> some View {
        MacCarePage(
            actions: store.macToolActions.filter { VetroFunction.care.contains($0.function) },
            facts: facts,
            onBack: { isCareOpen = false },
            onClose: { closeThen {} },
            run: { action in closeThen { Task { await action.run() } } }
        )
    }

    private func tileGroups(facts: FunctionFacts) -> some View {
        let tiles = store.macTiles(hasMacDetails: actions.openMacDetails != nil)
        return ForEach(MacTile.Group.allCases, id: \.self) { group in
            let items = tiles.filter { $0.group == group }
            if !items.isEmpty {
                VStack(spacing: 4) {
                    KitSectionHeader(title: group.title)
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

    @ViewBuilder
    private func blockNotes(facts: FunctionFacts) -> some View {
        let shown = store.notedInThisMac.filter { $0.block(facts) != .fileIsOnItsWay }
        let notes = FunctionBlock.notes(on: shown, facts: facts)
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(notes, id: \.self) { note in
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
    }

    private var header: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 10) {
            if !dynamicTypeSize.isAccessibilitySize {
                store.connectedMacGlyph.tile(size: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: hostName)
                    .kitType(.question)
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                Text(connectionLine)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            Spacer(minLength: 8)
            NotificationsButton(store: store, closeThen: closeThen)
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
            KitBarButton(kind: .close) { closeThen {} }
        }
        .accessibilityElement(children: .contain)
    }

    private var connectionLine: LocalizedStringResource {
        store.inputBlockReason?.title ?? store.connectedLine
    }

    @ViewBuilder
    private func tile(_ shown: MacTile, facts: FunctionFacts) -> some View {
        switch shown {
        case .sendPhotos:
            tile(VetroAction(.sendPhotos) { store.openPhotoPicker() }, facts: facts)
        case .sendFile:
            fileTile(facts: facts)
        case .gestures:
            tile("Gestures", systemImage: "hand.draw") { store.openPage = .gestures }
        case .care:
            tile("Care", systemImage: "wrench.and.screwdriver", closes: false) { isCareOpen = true }
                .accessibilityIdentifier("workspace.care")
        case .macDetails:
            tile("Mac Details", systemImage: "info.circle") { actions.openMacDetails?() }
        case .settings:
            tile("Settings", systemImage: "gearshape") { actions.openSettings() }
        case .sendClipboard, .lockMac, .sleepMac, .trackingSpeed, .gamepad, .pencil, .simulatorFingers:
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
        closes: Bool = true,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        let horizontal = compact && !dynamicTypeSize.isAccessibilitySize
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 7))
        return Button {
            if closes {
                closeThen { Task { await action() } }
            } else {
                Task { await action() }
            }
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
            .background(
                isOn ? KitTint.blue.solid : palette.card.color,
                in: .rect(cornerRadius: KitRadius.tile, style: .continuous)
            )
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
