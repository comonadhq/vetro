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
            Section {
                ForEach(keys, id: \.self, content: keyRow)
                    .onMove(perform: move)
            } footer: {
                Text(
                    scope == .otherApps
                        ? "These keys show in each app with no keys of its own."
                        : "These keys show while this app is in front."
                )
            }
            Section {
                Button {
                    page = .new
                } label: {
                    addRow(Text("New Shortcut"), systemImage: "keyboard")
                }
                .accessibilityIdentifier("shortcutEditor.new")
                ForEach(presetsToAdd, id: \.self) { action in
                    let label = ShortcutKeyLabel(.preset(action), in: scope)
                    Button {
                        store.changeShortcutKeys { $0.add(.preset(action), to: scope) }
                    } label: {
                        addRow(label.title, legend: label.legend, systemImage: "plus")
                    }
                    .accessibilityLabel(label.spokenName)
                }
            } header: {
                Text("Add a Key")
            } footer: {
                Text("To add a menu command, open Commands and tap its pin.")
            }
            if store.shortcutKeys.hasOwnKeys(in: scope) {
                Section {
                    Button(role: .destructive) {
                        isAskingToReset = true
                    } label: {
                        Text("Reset Keys")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .listRowBackground(palette.card.color)
            }
        }
        .scrollContentBackground(.hidden)
        .foregroundStyle(palette.textPrimary.color)
        .frame(maxWidth: KitMetrics.sheetWidth + 32)
        .confirmationDialog("Reset these keys?", isPresented: $isAskingToReset, titleVisibility: .visible) {
            Button("Reset Keys", role: .destructive) {
                store.changeShortcutKeys { $0.reset(scope) }
            }
        } message: {
            Text("The default keys come back. Shortcuts and menu commands that you added to this list are deleted.")
        }
    }

    private func keyRow(_ key: ShortcutBarKey) -> some View {
        let label = ShortcutKeyLabel(key, in: scope)
        return HStack(spacing: 10) {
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
            HStack(spacing: 10) {
                label.title
                Spacer(minLength: 0)
                if let legend = label.legend {
                    Text(verbatim: legend)
                        .font(.callout.monospaced())
                        .foregroundStyle(palette.textSecondary.color)
                }
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(palette.textSecondary.color)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
            .onTapGesture { edit(key) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label.spokenName)
            .accessibilityAddTraits(isOwn(key) ? .isButton : [])
            .accessibilityAction { edit(key) }
            .accessibilityAction(named: Text("Move Up")) { move(key, by: -1) }
            .accessibilityAction(named: Text("Move Down")) { move(key, by: 1) }
            .accessibilityIdentifier("shortcutEditor.key")
        }
        .frame(minHeight: 52)
        .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 16))
        .listRowBackground(palette.card.color)
    }

    private func addRow(_ title: Text, legend: String? = nil, systemImage: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(palette.textAction.color)
                .frame(width: 28)
            title
            Spacer(minLength: 0)
            if let legend {
                Text(verbatim: legend)
                    .font(.callout.monospaced())
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .foregroundStyle(palette.textPrimary.color)
        .frame(minHeight: 44)
        .contentShape(.rect)
        .listRowBackground(palette.card.color)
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
