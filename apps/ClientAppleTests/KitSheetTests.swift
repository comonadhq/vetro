import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("Kit Sheet")
struct KitSheetTests {
    @Test("The largest text size shows the full title of a sheet [control:sheet-title-fits]", arguments: [
        "Connection Check", "Drittanbieterlizenzen", "Tastatur und Trackpad"
    ])
    func largestTextSizeShowsTheFullTitle(title: String) async throws {
        let sheet = KitSheet(verbatimTitle: title, onBack: {}, onClose: {}, content: { EmptyView() })
            .environment(\.dynamicTypeSize, .accessibility5)

        let text = try await recognizeRenderedLines(in: sheet, size: CGSize(width: 375, height: 667), style: .light)
            .map(\.text).joined()

        #expect(Self.letters(of: text).contains(Self.letters(of: title)), "\(text)")
    }

    @Test("The largest text size keeps the words of a switch whole [control:switch-words-whole]")
    func largestTextSizeKeepsTheWordsOfASwitch() async throws {
        let card = KitCard {
            KitSwitchRow(
                glyph: KitRowGlyph(systemImage: "command", tint: .blue),
                title: "Clipboard Sync",
                sentence: "Text that you copy on the Mac is also ready here.",
                isOn: .constant(true)
            )
        }.environment(\.dynamicTypeSize, .accessibility5)

        let words = try await recognizeRenderedLines(in: card, size: CGSize(width: 339, height: 900), style: .light)
            .flatMap { $0.text.split(separator: " ").map(String.init) }

        #expect(words.contains("Clipboard"), "\(words)")
        #expect(words.contains("Sync"), "\(words)")
        #expect(words.contains("ready"), "\(words)")
    }

    private static func letters(of text: String) -> String {
        text.filter(\.isLetter)
    }
}
