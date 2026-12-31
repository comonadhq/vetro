import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import VetroClient

@Suite("The words of the drawn Mac")
struct SampleWordsTests {
    private static let languages = ["en-GB", "de", "fr", "es", "it", "pt-BR", "ja", "ko", "zh-Hans"]

    @Test("Each drawn word fits its place in each language [control:sample-words-fit]", arguments: languages)
    func wordsFit(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "\(language)")
        let bundle = try #require(Bundle(path: path))
        let desktop = SampleDesktop.translated(from: bundle)
        let words = desktop.words
        if language != "en-GB" {
            #expect(words.tripPlan != SampleWords().tripPlan)
            #expect(words.menus != SampleWords().menus)
        }
        let page: CGFloat = 532
        let title = DesktopCanvas.width(of: words.tripPlan, size: 15, weight: .semibold)
        #expect(desktop.shareButton.minX > SampleDesktop.Window.tripPlan.frame.midX + title / 2 + 12)
        #expect(desktop.shareButton.width >= DesktopCanvas.width(of: words.share, size: 15, weight: .medium) + 16)
        #expect(DesktopCanvas.width(of: words.headline, size: 28, weight: .bold) <= page)
        #expect(DesktopCanvas.width(of: words.detail, size: 16) <= page)
        #expect(DesktopCanvas.width(of: words.stay, size: 22, weight: .bold) <= page)
        #expect(DesktopCanvas.width(of: words.stayDetail, size: 16) <= page)
        for word in words.expenses {
            #expect(DesktopCanvas.width(of: word, size: 18, weight: .medium) <= 90, "\(word)")
        }
        for line in desktop.tasks + [desktop.prompt].compactMap(\.self) {
            #expect(DesktopCanvas.width(of: line, size: 20) <= page - 36, "\(line)")
        }
        let menus = ([words.photos] + words.menus).map { DesktopCanvas.width(of: $0, size: 14, weight: .bold) + 24 }
        #expect(menus.reduce(0, +) <= 900)
        #expect(DesktopCanvas.width(of: words.clock, size: 14, weight: .medium) <= 74)
    }
}
