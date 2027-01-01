import SwiftUI

extension WorkspaceRootView {
    @ViewBuilder
    func fitPill(places: SessionPlaces) -> some View {
        if !isToolFanOpen, let content = store.fitPill, places.frame(of: .fitPill) != nil {
            FitPill(store: store, content: content)
                .refusingPalms(for: store)
                .opacity(strengthBesideThePull)
                .placed(.fitPill, in: places, alignment: places.snapshot.isLeftHanded ? .leading : .trailing)
                .id(places.layout.keyboard?.arrangement)
                .transition(.opacity)
        }
    }
}
