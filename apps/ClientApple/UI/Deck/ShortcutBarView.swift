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
                ForEach(store.activeShortcutBindings) { binding in
                    shortcutButton(binding)
                }
                dictationButton
                pushClipboardButton
            }
            .padding(.horizontal, 2)
        }
        .frame(height: height)
        .accessibilityIdentifier("workspace.shortcutBar")
    }

    private var presetBadge: some View {
        Text(store.activeShortcutPreset.displayName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.textSecondary.color)
            .padding(.horizontal, 10)
            .frame(height: height)
            .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
            .accessibilityIdentifier("workspace.shortcutPresetBadge")
    }

    private func shortcutButton(_ binding: ShortcutBinding) -> some View {
        Button {
            Task { await store.triggerShortcut(binding.action) }
        } label: {
            HStack(spacing: 5) {
                Text(binding.title)
                    .font(.caption.weight(.semibold))
                Text(binding.keyLegend)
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
        .disabled(!store.isEffectiveInputEnabled)
        .accessibilityLabel("\(binding.title) \(binding.keyLegend)")
        .accessibilityIdentifier("workspace.shortcut.\(binding.action.rawValue)")
    }

    private var dictationButton: some View {
        let isActive = store.dictationState.isActive
        return Button {
            Task { await store.toggleDictation() }
        } label: {
            Label(isActive ? "Stop" : "Dictate", systemImage: isActive ? "mic.fill" : "mic")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isActive ? Color.white : palette.textBarGlyph.color)
                .padding(.horizontal, 12)
                .frame(height: height)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(
            .regular.tint(isActive ? KitTint.blue.color : palette.barButton.color).interactive(),
            in: .capsule
        )
        .disabled(!store.isEffectiveInputEnabled && !isActive)
        .accessibilityIdentifier("workspace.dictationButton")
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
        .accessibilityIdentifier("workspace.pushClipboardButton")
    }
}
