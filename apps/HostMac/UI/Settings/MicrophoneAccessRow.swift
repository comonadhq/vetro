import SwiftUI

private let palette = KitPalette.standard

struct MicrophoneAccessRow: View {
    let mac: HostSessionController
    @State private var access: DesktopMicrophones.Access?

    var body: some View {
        let shown = access ?? mac.ask.services.preferences.microphones.access()
        KitRow(
            glyph: KitRowGlyph(systemImage: "mic.fill", tint: .gray),
            title: HostFunction.microphone.title,
            subtitle: shown == .refused
                ? "Ask cannot hear you. Turn on Vetro for Mac in the list." : HostFunction.microphone.sentence
        ) {
            Text(verbatim: shown.word)
                .foregroundStyle(shown == .refused ? palette.textDestructive.color : palette.textSecondary.color)
            if shown == .refused {
                Button("Open Settings") {
                    Task { await mac.ask.services.desktop.take(.microphoneAccess, on: mac) }
                }
                .buttonStyle(.kit())
            }
        }
        .home(.microphone)
        .task {
            repeat { access = mac.ask.services.preferences.microphones.access() }
            while await (try? Task.sleep(for: .seconds(1))) != nil
        }
    }
}

extension DesktopMicrophones.Access {
    var word: String {
        switch self {
        case .notAsked: "Not Asked Yet"
        case .allowed: "Allowed"
        case .refused: "Not Allowed"
        }
    }
}
