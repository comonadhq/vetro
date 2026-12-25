import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ShortcutEditorSheetView: View {
    enum Page: Equatable {
        case keys
        case new
        case edit(OwnShortcut)

        var title: LocalizedStringResource {
            switch self {
            case .keys: "Edit Shortcut Bar"
            case .new: "New Shortcut"
            case .edit: "Edit Shortcut"
            }
        }
    }

    let store: WorkspaceStore
    let app: FrontmostAppBundleID?

    @State private var page: Page
    @State private var scope: ShortcutScope
    @State private var isAskingToReset = false
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let symbolInset: CGFloat = 6

    init(store: WorkspaceStore, app: FrontmostAppBundleID?, page: Page = .keys) {
        self.store = store
        self.app = app
        _page = State(initialValue: page)
        _scope = State(initialValue: app.map(ShortcutScope.app) ?? .otherApps)
    }

    private var keys: [ShortcutBarKey] {
        store.shortcutKeys.keys(in: scope)
    }

    private var presetsToAdd: [ShortcutAction] {
        ShortcutAction.allCases.filter { !keys.contains(.preset($0)) }
    }

    var body: some View {
        KitSheet(
            title: page.title,
            onBack: page == .keys ? nil : { page = .keys },
            onClose: store.closeShortcutEditor
        ) {
            switch page {
            case .keys:
                list
            case .new:
                ShortcutRecorderView(old: nil) { save($0, replacing: nil) }
            case let .edit(own):
                ShortcutRecorderView(old: own) { save($0, replacing: own) }
            }
        }
        .onChange(of: app) { _, app in
            if let app, page == .keys {
                scope = .app(app)
            }
        }
    }

    private func save(_ own: OwnShortcut, replacing old: OwnShortcut?) {
        store.saveOwnShortcut(own, replacing: old, in: scope)
        page = .keys
    }

    private var list: some View {
        List {
            if let app {
                Section {
                    Picker("Shortcut Bar", selection: $scope) {
                        Text("This App").tag(ShortcutScope.app(app))
                        Text("Other Apps").tag(ShortcutScope.otherApps)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("shortcutEditor.scope")
                }
                .kitListSection(isFirst: true)
            }
            Section {
                ForEach(keys, id: \.self, content: keyRow)
                    .onMove(perform: move)
            } footer: {
                KitFooter(
                    text: scope == .otherApps
                        ? "These keys show in each app with no keys of its own."
                        : "These keys show while this app is in front."
                )
                .kitListFooter()
            }
            .kitListSection(isFirst: app == nil)
            newKeys
            if store.shortcutKeys.hasOwnKeys(in: scope) {
                Section {
                    KitActionRow(title: "Reset Keys", role: .destructive) {
                        isAskingToReset = true
                    }
                    .kitListRow()
                }
                .kitListSection()
            }
        }
        .kitListPage()
        .foregroundStyle(palette.textPrimary.color)
        .confirmationDialog("Reset these keys?", isPresented: $isAskingToReset, titleVisibility: .visible) {
            Button("Reset Keys", role: .destructive) {
                store.changeShortcutKeys { $0.reset(scope) }
            }
        } message: {
            Text("The default keys come back. Shortcuts and menu commands that you added to this list are deleted.")
        }
    }

    private var newKeys: some View {
        Section {
            Button {
                page = .new
            } label: {
                addRow(Text("New Shortcut"), systemImage: "keyboard")
            }
            .kitListRow()
            .accessibilityIdentifier("shortcutEditor.new")
            ForEach(presetsToAdd, id: \.self) { action in
                let label = ShortcutKeyLabel(.preset(action), in: scope)
                Button {
                    store.changeShortcutKeys { $0.add(.preset(action), to: scope) }
                } label: {
                    addRow(label.title, legend: label.legend, systemImage: "plus")
                }
                .kitListRow()
                .accessibilityLabel(label.spokenName)
            }
        } header: {
            KitSectionHeader(title: "Add a Key")
                .kitListHeader()
        } footer: {
            if scope != .otherApps, store.isMenuSearchKnownToMac {
                KitFooter(text: "To add a menu command, open Commands and tap its pin.")
                    .kitListFooter()
            }
        }
        .kitListSection()
    }

    private func keyRow(_ key: ShortcutBarKey) -> some View {
        let label = ShortcutKeyLabel(key, in: scope)
        return row {
            Button {
                store.changeShortcutKeys { $0.remove(key, from: scope) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white, KitTint.red.color)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove Key")
            .accessibilityValue(label.spokenName)
        } texts: {
            texts(label.title, legend: label.legend)
                .contentShape(.rect)
                .onTapGesture { edit(key) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label.spokenName)
                .accessibilityAddTraits(isOwn(key) ? .isButton : [])
                .accessibilityAction { edit(key) }
                .accessibilityAction(named: Text("Move Up")) { move(key, by: -1) }
                .accessibilityAction(named: Text("Move Down")) { move(key, by: 1) }
                .accessibilityIdentifier("shortcutEditor.key")
        } handle: {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(palette.textSecondary.color)
                .contentShape(.rect)
                .onTapGesture { edit(key) }
                .accessibilityHidden(true)
        }
        .kitListRow()
    }

    private func addRow(_ title: Text, legend: String? = nil, systemImage: String) -> some View {
        row {
            Image(systemName: systemImage)
                .foregroundStyle(palette.textAction.color)
                .frame(width: 44, height: 44)
        } texts: {
            texts(title, legend: legend)
        } handle: {
            EmptyView()
        }
        .foregroundStyle(palette.textPrimary.color)
        .contentShape(.rect)
    }

    private func row(
        @ViewBuilder symbol: () -> some View,
        @ViewBuilder texts: () -> some View,
        @ViewBuilder handle: () -> some View
    ) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 0) {
                        symbol()
                        Spacer(minLength: 0)
                        handle()
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    texts()
                        .padding(.leading, KitMetrics.rowInset - Self.symbolInset)
                        .padding(.bottom, 10)
                }
            } else {
                HStack(spacing: 10) {
                    symbol()
                    texts()
                        .padding(.vertical, 10)
                    handle()
                }
            }
        }
        .padding(.leading, Self.symbolInset)
        .padding(.trailing, KitMetrics.rowInset)
        .frame(minHeight: rowHeight)
    }

    private func texts(_ title: Text, legend: String?) -> some View {
        let layout = kitRowLayout(for: dynamicTypeSize)
        return layout {
            title
                .frame(maxWidth: .infinity, alignment: .leading)
            if let legend {
                Text(verbatim: legend)
                    .font(.callout.monospaced())
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
    }

    private func isOwn(_ key: ShortcutBarKey) -> Bool {
        if case .own = key { true } else { false }
    }

    private func edit(_ key: ShortcutBarKey) {
        if case let .own(own) = key {
            page = .edit(own)
        }
    }

    private func move(_ key: ShortcutBarKey, by places: Int) {
        store.changeShortcutKeys { $0.move(key, by: places, in: scope) }
    }

    private func move(from sources: IndexSet, to destination: Int) {
        guard let source = sources.first, keys.indices.contains(source) else {
            return
        }
        move(keys[source], by: destination > source ? destination - source - 1 : destination - source)
    }
}
