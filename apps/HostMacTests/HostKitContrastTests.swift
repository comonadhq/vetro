import Foundation
import Testing
@testable import VetroHost

@Suite("Host kit color tokens")
struct HostKitContrastTests {
    private static let minimumTextRatio = 4.5

    @Test("Consent and navigation stay distinct and keep readable white labels while pressed")
    func actionFills() throws {
        #expect(KitButtonRole.prominent.fill == .action)
        #expect(KitButtonRole.consent.fill == .consent)
        for role in [KitButtonRole.prominent, .consent] {
            let fill = try #require(role.fill)
            for pressed in [false, true] {
                let background = KitRGB(hex: fill.hex(pressed: pressed))
                #expect(contrastRatio(KitRGB(hex: 0xFFFFFF), background) >= Self.minimumTextRatio)
            }
        }
    }

    @Test("Each text token reaches 4.5:1 on the canvas, card and control in light and dark")
    func eachTextTokenMeetsTextContrast() {
        let palette = KitPalette.standard
        let texts: [KeyPath<KitPalette, KitTone>] = [
            \.textPrimary, \.textSecondary, \.textAction, \.textDestructive, \.textCaution
        ]
        let surfaces: [KeyPath<KitPalette, KitTone>] = [\.canvas, \.card, \.control]

        let failures = texts.flatMap { text in
            surfaces.flatMap { surface in
                lowContrastPairs(text: palette[keyPath: text], surface: palette[keyPath: surface])
                    .map { "\(text) on \(surface) in \($0)" }
            }
        }

        #expect(failures.isEmpty)
    }

    @Test(
        "The contrast ratio matches the WCAG reference values around the 4.5 limit",
        arguments: [(UInt32(0x767676), 4.54), (UInt32(0x777777), 4.48)]
    )
    func ratioMatchesReferenceValues(text: UInt32, expectedRatio: Double) {
        let ratio = contrastRatio(KitRGB(hex: text), KitRGB(hex: 0xFFFFFF))

        #expect(abs(ratio - expectedRatio) < 0.005)
    }

    private func lowContrastPairs(text: KitTone, surface: KitTone) -> [String] {
        [("light", text.light, surface.light), ("dark", text.dark, surface.dark)].compactMap { appearance, ink, paper in
            let ratio = contrastRatio(ink, paper)
            return ratio < Self.minimumTextRatio ? "\(appearance) at \(ratio)" : nil
        }
    }

    private func contrastRatio(_ first: KitRGB, _ second: KitRGB) -> Double {
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    private func luminance(_ rgb: KitRGB) -> Double {
        0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }

    private func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}
