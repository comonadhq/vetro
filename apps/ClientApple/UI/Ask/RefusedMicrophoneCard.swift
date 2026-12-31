import SwiftUI

struct RefusedMicrophoneCard: View {
    var body: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "mic.slash.fill", tint: .caution),
                title: DictationBackendError.permissionDenied.userMessage,
                trailing: { EmptyView() }
            )
            AppSettingsRow()
        }
    }
}
