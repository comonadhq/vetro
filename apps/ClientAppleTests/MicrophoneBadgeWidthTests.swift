import SwiftUI
import Testing
@testable import VetroClient

@Suite("The width of the red microphone badge")
@MainActor
struct MicrophoneBadgeWidthTests {
    @Test(
        "In each language, the badge fits its place at the largest text [control:mic-badge-width]",
        arguments: ["en", "de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]
    )
    func badgeFitsItsPlace(language: String) {
        let badge = ModeBadge(
            id: "microphone",
            title: "Microphone On",
            systemImage: "mic.fill",
            tint: .red,
            staysOpen: true,
            stopLabel: "Stop the Microphone",
            onStop: {}
        )
        .fixedSize()
        .dynamicTypeSize(.accessibility2)
        .environment(\.locale, Locale(identifier: language))
        let size = UIHostingController(rootView: badge).sizeThatFits(in: CGSize(width: 1000, height: 1000))
        #expect(size.width > 60)
        #expect(size.width <= MicrophoneBadge.widest)
        #expect(size.height <= MicrophoneBadge.height + 10)
    }
}
