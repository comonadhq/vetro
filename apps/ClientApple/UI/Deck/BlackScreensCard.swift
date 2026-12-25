import SwiftUI

private let palette = KitPalette.standard

struct BlackScreensCard: View {
    let store: WorkspaceStore

    var body: some View {
        if store.areMacScreensBlack {
            KitCard {
                KitRow(glyph: VetroFunction.blackScreens.glyph, title: "The screens of this Mac show black.") {
                    Button {
                        Task { await store.showPictureOfTheMacAgain() }
                    } label: {
                        Text("Show Picture")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textAction.color)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the picture on the screens of this Mac again.")
                    .accessibilityIdentifier("workspace.showPicture")
                }
            }
        }
    }
}
