import SwiftUI

struct DeviceGroupManagerSheetView: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var newGroupName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Create Group") {
                    HStack {
                        TextField("Group name", text: $newGroupName)
                            .textInputAutocapitalization(.words)
                        Button("Add") {
                            let name = newGroupName
                            newGroupName = ""
                            Task { _ = await store.createDeviceGroup(named: name) }
                        }
                        .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(DeviceGroup.suggestedPresetNames, id: \.self) { preset in
                                Button(preset) {
                                    Task { _ = await store.createDeviceGroup(named: preset) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Section("Device Groups") {
                    if store.deviceGroups.isEmpty {
                        Text("No Device Groups yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.deviceGroups) { group in
                            HStack {
                                Text(group.name)
                                Spacer()
                                Text("\(store.hosts(inGroupID: group.id).count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) {
                                    Task { await store.deleteDeviceGroup(group) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Device Groups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}
