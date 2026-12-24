import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ShortcutBarView: View {
    let store: WorkspaceStore
    let height: CGFloat

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                presetBadge
                ForEach(store.keptCommandsOfFrontApp, id: \.self) { command in
                    keptButton(command)
                }
                ForEach(store.activeShortcutBindings) { binding in
                    shortcutButton(binding)
                }
                pushClipboardButton
            }
            .padding(.horizontal, 2)
        }
        .frame(height: height)
        .accessibilityIdentifier("workspace.shortcutBar")
    }

    private var presetBadge: some View {
        Text(store.activeShortcutPreset.localizedDisplayName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .padding(.horizontal, 10)
            .frame(height: height)
            .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
            .accessibilityIdentifier("workspace.shortcutPresetBadge")
    }

    private func keptButton(_ command: MenuCommandName) -> some View {
        Button {
            Task { await store.runMenuCommand(command) }
        } label: {
            Label {
                Text(verbatim: command.title)
            } icon: {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.textBarGlyph.color)
            .padding(.horizontal, 12)
            .frame(height: height)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .capsule)
        .contextMenu {
            Button("Remove Key", systemImage: "pin.slash", role: .destructive) { store.setKept(false, command) }
        }
        .accessibilityLabel(Text(verbatim: "\(command.title), \(command.menuPath)"))
        .accessibilityAction(named: "Remove Key") { store.setKept(false, command) }
        .accessibilityIdentifier("workspace.keptCommand")
    }

    private func shortcutButton(_ binding: ShortcutBinding) -> some View {
        let localizedTitle = store.activeShortcutPreset.localizedTitle(for: binding.action)
        return Button {
            Task { await store.triggerShortcut(binding) }
        } label: {
            HStack(spacing: 5) {
                Text(localizedTitle)
                    .font(.caption.weight(.semibold))
                Text(verbatim: binding.keyLegend)
                    .font(.caption2.monospaced())
                    .foregroundStyle(palette.textSecondary.color)
            }
            .foregroundStyle(palette.textBarGlyph.color)
            .padding(.horizontal, 12)
            .frame(height: height)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .capsule)
        .accessibilityLabel(Text("\(localizedTitle) \(binding.keyLegend)"))
        .accessibilityHint(
            WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: store.isEffectiveInputEnabled)
                .map { Text($0) } ?? Text("")
        )
        .accessibilityIdentifier("workspace.shortcut.\(binding.action.rawValue)")
    }

    private var pushClipboardButton: some View {
        Button {
            Task { await store.pushClipboardToHost() }
        } label: {
            Label("Send Clipboard", systemImage: "doc.on.clipboard")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .padding(.horizontal, 12)
                .frame(height: height)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .capsule)
        .disabled(!store.isEffectiveInputEnabled)
        .accessibilityHint(
            WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: store.isEffectiveInputEnabled)
                .map { Text($0) } ?? Text("")
        )
        .accessibilityIdentifier("workspace.pushClipboardButton")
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
