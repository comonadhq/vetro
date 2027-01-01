import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ShortcutBarView: View {
    let store: WorkspaceStore
    let height: CGFloat

    var body: some View {
        let scope = store.shownShortcutScope
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if store.isAutoPasswordInputWanted {
                    passwordAutoFillButton
                }
                ForEach(store.shownShortcutKeys, id: \.self) { key in
                    keyButton(key, in: scope)
                }
                if store.canOpenManualPasswordInput, !store.isAutoPasswordInputWanted {
                    passwordAutoFillButton
                }
                editButton(scope)
            }
            .padding(.horizontal, 2)
        }
        .frame(height: height)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .gesture(PalmGuard(store: store))
        .accessibilityIdentifier("workspace.shortcutBar")
    }

    func use(_ run: @escaping @MainActor () async -> Void) {
        guard !store.isPalmOnControls else {
            return
        }
        Task { await run() }
    }

    private var passwordAutoFillButton: some View {
        let isActive = store.isPasswordInputActive
        return Button {
            use { store.toggleManualPasswordInput() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "key.fill")
                    .font(.caption.weight(.semibold))
                Text("Passwords")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(isActive ? palette.textAction.color : palette.textBarGlyph.color)
            .padding(.horizontal, 10)
            .frame(height: height)
            .contentShape(.capsule.inset(by: -6))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .capsule)
        .pillHighlight()
        .accessibilityLabel("Password AutoFill")
        .accessibilityIdentifier("workspace.passwordAutoFillButton")
    }

    private func editButton(_ scope: ShortcutScope) -> some View {
        Button {
            use { store.openShortcutEditor() }
        } label: {
            HStack(spacing: 5) {
                Text(scope.title)
                Image(systemName: "pencil")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .padding(.horizontal, 10)
            .frame(height: height)
            .contentShape(.capsule.inset(by: -6))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .capsule)
        .pillHighlight()
        .accessibilityLabel("Edit Shortcut Bar")
        .accessibilityValue(Text(scope.title))
        .accessibilityIdentifier("workspace.editShortcutBar")
        .home(.editShortcutBar)
    }

    private func keyButton(_ key: ShortcutBarKey, in scope: ShortcutScope) -> some View {
        let label = ShortcutKeyLabel(key, in: scope)
        return Button {
            use { await store.press(key, in: scope) }
        } label: {
            HStack(spacing: 5) {
                if case .command = key {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary.color)
                }
                label.title
                    .font(.caption.weight(.semibold))
                if let legend = label.legend {
                    Text(verbatim: legend)
                        .font(.caption2.monospaced())
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
            .foregroundStyle(palette.textBarGlyph.color)
            .padding(.horizontal, 12)
            .frame(height: height)
            .contentShape(.capsule.inset(by: -6))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .capsule)
        .pillHighlight()
        .accessibilityLabel(label.spokenName)
        .accessibilityHint(
            WorkspaceAccessibilityCopy.remoteInputHint(
                isInputEnabled: store.isEffectiveInputEnabled,
                block: store.inputBlockReason
            )
            .map { Text($0) } ?? Text("")
        )
        .accessibilityIdentifier(label.identifier)
    }
}

struct ShortcutKeyLabel {
    let title: Text
    let legend: String?
    let spokenName: Text
    let identifier: String

    init(_ key: ShortcutBarKey, in scope: ShortcutScope) {
        switch key {
        case let .preset(action):
            let name = scope.preset.localizedTitle(for: action)
            let stroke = scope.preset.keyStroke(for: action)
            title = Text(name)
            legend = stroke.shown?.legend
            spokenName = Text("\(name) \(stroke.shown?.spokenName ?? "")")
            identifier = "workspace.shortcut.\(action.rawValue)"
        case let .command(command):
            title = Text(verbatim: command.title)
            legend = nil
            spokenName = Text(verbatim: "\(command.title), \(command.menuPath)")
            identifier = "workspace.keptCommand"
        case let .own(own):
            let shown = own.keyStroke.shown
            title = Text(verbatim: own.name.isEmpty ? shown?.legend ?? "" : own.name)
            legend = own.name.isEmpty ? nil : shown?.legend
            spokenName = Text(verbatim: "\(own.name) \(shown?.spokenName ?? "")")
            identifier = "workspace.ownShortcut"
        }
    }
}

extension ShortcutScope {
    var title: LocalizedStringResource {
        if case .app = self, preset == .universal {
            return "This App"
        }
        return preset.localizedDisplayName
    }
}

extension ShortcutPreset {
    var localizedDisplayName: LocalizedStringResource {
        switch self {
        case .universal: "Mac"
        case .terminal: "Terminal"
        case .xcode: "Xcode"
        case .browser: "Browser"
        case .finder: "Finder"
        case .codeEditor: "Editor"
        }
    }

    func localizedTitle(for action: ShortcutAction) -> LocalizedStringResource {
        if self == .xcode, action == .quickOpen {
            return "Open Quickly"
        }
        return Self.commonLocalizedTitle(for: action) ?? Self.appLocalizedTitle(for: action)
    }

    private static func commonLocalizedTitle(for action: ShortcutAction) -> LocalizedStringResource? {
        switch action {
        case .copy: "Copy"
        case .paste: "Paste"
        case .undo: "Undo"
        case .find: "Find"
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        case .interrupt: "Interrupt"
        case .clearScreen: "Clear"
        case .build: "Build"
        case .run, .stop, .commandPalette, .quickOpen, .reload, .addressBar, .goToFolder, .newFolder, .getInfo:
            nil
        }
    }

    private static func appLocalizedTitle(for action: ShortcutAction) -> LocalizedStringResource {
        switch action {
        case .run: "Run"
        case .stop: "Stop"
        case .commandPalette: "Command Palette"
        case .quickOpen: "Quick Open"
        case .reload: "Reload"
        case .addressBar: "Address"
        case .goToFolder: "Go to Folder"
        case .newFolder: "New Folder"
        case .getInfo: "Get Info"
        case .copy, .paste, .undo, .find, .newTab, .closeTab, .interrupt, .clearScreen, .build:
            preconditionFailure("Unhandled common shortcut action \(action)")
        }
    }
}
