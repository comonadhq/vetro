import SwiftUI
import UIKit

struct RefusedMicrophoneCard: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "mic.slash.fill", tint: .caution),
                title: DictationBackendError.permissionDenied.userMessage,
                trailing: { EmptyView() }
            )
            KitActionRow(title: "Open Settings") { openVetroSettings(with: openURL) }
                .accessibilityIdentifier("voice.openSettings")
        }
    }
}

@MainActor
func openVetroSettings(with openURL: OpenURLAction) {
    if let settings = URL(string: UIApplication.openSettingsURLString) {
        openURL(settings)
    }
}
