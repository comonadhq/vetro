import SwiftUI

private let palette = KitPalette.standard

struct DeviceGroupManagerSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var newGroupName = ""

    var body: some View {
        KitSheet(title: "Device Groups", onClose: { dismiss() }, content: {
            List {
                Section {
                    if store.deviceGroups.isEmpty {
                        KitRow(title: "No Device Groups yet.")
                            .groupRowStyle()
                    } else {
                        ForEach(store.deviceGroups) { group in
                            KitRow(
                                glyph: KitRowGlyph(systemImage: "square.stack.3d.up.fill", tint: .indigo),
                                title: group.name
                            ) {
                                Text(macCountLine(store.hosts(inGroupID: group.id).count))
                                    .foregroundStyle(palette.textSecondary.color)
                            }
                            .groupRowStyle()
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) {
                                    Task { await store.deleteDeviceGroup(group) }
                                }
                            }
                        }
                    }
                } header: {
                    KitSectionHeader(title: "Groups")
                        .padding(.horizontal, -KitMetrics.rowInset)
                } footer: {
                    if !store.deviceGroups.isEmpty {
                        Text("Swipe left on a group to delete it.")
                            .font(.footnote)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }

                Section {
                    KitFieldRow(title: "Name") {
                        TextField("Group name", text: $newGroupName, prompt: Text("New Group"))
                            .textInputAutocapitalization(.words)
                    }
                    .groupRowStyle()
                    KitActionRow(title: "Add Group") {
                        let name = newGroupName
                        newGroupName = ""
                        Task { _ = await store.createDeviceGroup(named: name) }
                    }
                    .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .groupRowStyle()
                } header: {
                    KitSectionHeader(title: "Add a Group")
                        .padding(.horizontal, -KitMetrics.rowInset)
                } footer: {
                    presetButtons
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(28)
            .frame(maxWidth: KitMetrics.sheetWidth + 2 * KitMetrics.rowInset)
            .frame(maxWidth: .infinity)
        })
    }

    private var presetButtons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DeviceGroup.suggestedPresetNames, id: \.self) { preset in
                    Button(preset) {
                        Task { _ = await store.createDeviceGroup(named: preset) }
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.vertical, 6)
        }
        .scrollClipDisabled()
    }

    private func macCountLine(_ count: Int) -> String {
        count == 1 ? "1 Mac" : "\(count) Macs"
    }
}

private extension View {
    func groupRowStyle() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(palette.card.color)
            .listRowSeparatorTint(palette.divider.color)
    }
}
