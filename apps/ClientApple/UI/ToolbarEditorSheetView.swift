import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ToolbarEditorSheetView: View {
    let store: WorkspaceStore
    let onDismiss: () -> Void
    @State private var selectedRow: ToolbarEditableRow = .systemActions

    var body: some View {
        KitSheet(
            title: String(localized: "Keyboard Toolbar"),
            subtitle: String(localized: "Arrange function and modifier keys and choose each hold action."),
            onClose: onDismiss
        ) {
            KitScrollPage {
                Picker("Toolbar Row", selection: $selectedRow) {
                    ForEach(ToolbarEditableRow.allCases) { row in
                        Text(row.title).tag(row)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("toolbarEditor.rowPicker")

                let keyIDs = store.toolbarConfiguration.keyIDs(for: selectedRow)
                KitSection(
                    header: String(localized: selectedRow.sectionTitle),
                    footer: String(localized: "The workspace deck bar stays fixed. Changes save on this device.")
                ) {
                    ForEach(Array(keyIDs.enumerated()), id: \.element) { index, keyID in
                        toolbarKeyRow(keyID: keyID, index: index, totalCount: keyIDs.count)
                    }
                }

                if selectedRow == .modifierRow {
                    KitSection(
                        header: String(localized: "Additional Modifier Hold Actions"),
                        footer: String(localized: "Right Option and Right Command appear on wide keyboards.")
                    ) {
                        ForEach(KeyboardToolbarCatalog.extraModifierKeyIDs, id: \.self) { keyID in
                            fixedHoldOnlyKeyRow(keyID: keyID)
                        }
                    }
                }

                KitSection {
                    KitActionRow(title: String(localized: "Reset Toolbar to Defaults"), role: .destructive) {
                        store.resetToolbarConfiguration()
                    }
                    .accessibilityIdentifier("toolbarEditor.resetButton")
                }
            }
        }
    }

    private func toolbarKeyRow(keyID: String, index: Int, totalCount: Int) -> some View {
        let descriptor = KeyboardToolbarCatalog.descriptor(forKeyID: keyID)
        let holdAction = store.toolbarConfiguration.holdAction(forKeyID: keyID)
        let tapTitle = String(localized: descriptor.title)
        let holdTitle = String(localized: holdAction.displayTitle)
        return KitRow(
            glyph: KitRowGlyph(systemImage: descriptor.systemImage, tint: descriptor.tint),
            title: tapTitle,
            subtitle: "Hold: \(holdTitle)"
        ) {
            HStack(spacing: 6) {
                holdActionMenu(keyID: keyID, tapTitle: tapTitle, current: holdAction)
                Button {
                    store.moveToolbarKey(in: selectedRow, from: index, to: index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(index == 0 ? palette.textSecondary.color.opacity(0.4) : palette.textPrimary.color)
                .disabled(index == 0)
                .accessibilityLabel("Move \(tapTitle) earlier")

                Button {
                    store.moveToolbarKey(in: selectedRow, from: index, to: index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(
                    index + 1 >= totalCount ? palette.textSecondary.color.opacity(0.4) : palette.textPrimary.color
                )
                .disabled(index + 1 >= totalCount)
                .accessibilityLabel("Move \(tapTitle) later")
            }
        }
    }

    private func fixedHoldOnlyKeyRow(keyID: String) -> some View {
        let descriptor = KeyboardToolbarCatalog.descriptor(forKeyID: keyID)
        let holdAction = store.toolbarConfiguration.holdAction(forKeyID: keyID)
        let tapTitle = String(localized: descriptor.title)
        let holdTitle = String(localized: holdAction.displayTitle)
        return KitRow(
            glyph: KitRowGlyph(systemImage: descriptor.systemImage, tint: descriptor.tint),
            title: tapTitle,
            subtitle: "Hold: \(holdTitle)"
        ) {
            holdActionMenu(keyID: keyID, tapTitle: tapTitle, current: holdAction)
        }
    }

    private func holdActionMenu(keyID: String, tapTitle: String, current: ToolbarHoldAction) -> some View {
        Menu {
            Button {
                store.setToolbarHoldAction(.none, forKeyID: keyID)
            } label: {
                menuChoiceLabel("None", selected: current == .none)
            }
            Section("Modifiers (Hold Down / Lift Up)") {
                ForEach(ToolbarModifierKey.allCases) { modifier in
                    Button {
                        store.setToolbarHoldAction(.modifier(modifier), forKeyID: keyID)
                    } label: {
                        menuChoiceLabel(
                            String(localized: modifier.title),
                            selected: current == .modifier(modifier)
                        )
                    }
                }
            }
            Section("System & Media Actions") {
                ForEach(SystemAction.allCases, id: \.rawValue) { action in
                    Button {
                        store.setToolbarHoldAction(.systemAction(action), forKeyID: keyID)
                    } label: {
                        menuChoiceLabel(
                            String(localized: KeyboardToolbarCatalog.systemActionTitle(action)),
                            selected: current == .systemAction(action)
                        )
                    }
                }
            }
            Section("Mac Shortcuts") {
                ForEach(ToolbarShortcutPreset.allCases) { preset in
                    Button {
                        store.setToolbarHoldAction(.shortcut(preset), forKeyID: keyID)
                    } label: {
                        menuChoiceLabel(
                            String(localized: preset.title),
                            selected: current == .shortcut(preset)
                        )
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("Hold")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(current == .none ? palette.textBadge.color : palette.textAction.color)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                current == .none ? palette.badge.color : palette.textAction.color.opacity(0.14),
                in: .capsule
            )
        }
        .accessibilityLabel("Hold action for \(tapTitle)")
        .accessibilityValue(String(localized: current.displayTitle))
    }

    private func menuChoiceLabel(_ title: String, selected: Bool) -> some View {
        Label(title, systemImage: selected ? "checkmark" : "")
    }
}
