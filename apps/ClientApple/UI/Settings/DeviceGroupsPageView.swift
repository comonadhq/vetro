import SwiftUI

private let palette = KitPalette.standard

struct DeviceGroupsPageView: View {
    let store: WorkspaceStore
    @State private var newGroupName = ""

    var body: some View {
        List {
            Section {
                if store.deviceGroups.isEmpty {
                    KitRow(title: "No Device Groups yet.")
                        .kitListRow()
                } else {
                    ForEach(store.deviceGroups) { group in
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "square.stack.3d.up.fill", tint: .indigo),
                            verbatimTitle: group.name
                        ) {
                            Text("\(store.hosts(inGroupID: group.id).count) Macs")
                                .foregroundStyle(palette.textSecondary.color)
                        }
                        .kitListRow()
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                Task { await store.deleteDeviceGroup(group) }
                            }
                        }
                    }
                }
            } header: {
                KitSectionHeader(title: "Groups")
                    .kitListHeader()
            } footer: {
                if !store.deviceGroups.isEmpty {
                    KitFooter(text: "Swipe left on a group to delete it.")
                        .kitListFooter()
                }
            }
            .kitListSection(isFirst: true)

            Section {
                KitFieldRow(title: "Name") {
                    TextField("Group name", text: $newGroupName, prompt: Text("New Group"))
                        .textInputAutocapitalization(.words)
                }
                .kitListRow()
                KitActionRow(title: "Add Group") {
                    let name = newGroupName
                    newGroupName = ""
                    Task { _ = await store.createDeviceGroup(named: name) }
                }
                .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .kitListRow()
            } header: {
                KitSectionHeader(title: "Add a Group")
                    .kitListHeader()
            } footer: {
                presetButtons
            }
            .kitListSection()
        }
        .home(.deviceGroups)
        .kitListPage()
    }

    private var presetButtons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DeviceGroup.suggestedPresetNames, id: \.key) { preset in
                    Button(preset) {
                        Task { _ = await store.createDeviceGroup(named: String(localized: preset)) }
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.vertical, 6)
        }
        .scrollClipDisabled()
    }
}
