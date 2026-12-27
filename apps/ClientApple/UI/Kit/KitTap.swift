import SwiftUI

extension EnvironmentValues {
    @Entry var storeThatRefusesPalms: WorkspaceStore?
}

struct KitTap<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    @Environment(\.storeThatRefusesPalms) private var store

    var body: some View {
        Button {
            if let store {
                store.runUnlessPalm(action)
            } else {
                action()
            }
        } label: {
            label
        }
        .buttonStyle(.plain)
    }
}

extension View {
    func refusingPalms(for store: WorkspaceStore) -> some View {
        gesture(PalmGuard(store: store))
            .environment(\.storeThatRefusesPalms, store)
    }
}
