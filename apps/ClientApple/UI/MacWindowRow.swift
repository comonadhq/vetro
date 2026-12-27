import SwiftUI

struct MacWindowRow: View {
    let window: RecentWindow
    let artwork: MacAppArtwork
    var hostName: String?
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        KitRow(
            glyph: artwork.glyph,
            verbatimTitle: window.shownTitle,
            verbatimSubtitle: window.subtitle(on: hostName),
            action: action
        )
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
    }
}
