import SwiftUI

private let palette = KitPalette.standard

struct DeviceGroupFilter: View {
    let store: WorkspaceStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(label: Text("All"), isSelected: store.selectedGroupID == nil) {
                    store.selectedGroupID = nil
                }
                ForEach(store.deviceGroups) { group in
                    chip(label: Text(verbatim: group.name), isSelected: store.selectedGroupID == group.id) {
                        store.selectedGroupID = group.id
                    }
                }
            }
        }
    }

    private func chip(label: Text, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : palette.textPrimary.color)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(isSelected ? KitTint.blue.color : palette.card.color, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
