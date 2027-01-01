import Testing
@testable import VetroClient

@Suite("Client kit color tokens")
struct ClientKitTokensTests {
    struct ReferencePair: Sendable {
        let text: UInt32
        let surface: UInt32
        let expectedRatio: Double
    }

    @Test("Navigation and consent keep readable white labels while pressed")
    func actionFills() {
        for role in KitButtonFill.allCases {
            for pressed in [false, true] {
                let background = KitRGB(hex: role.hex(pressed: pressed))
                #expect(KitContrast.ratio(KitRGB(hex: 0xFFFFFF), background) >= KitContrast.minimumTextRatio)
            }
        }
        #expect(KitButtonFill.action.hex() == 0x2F6FE4)
        #expect(KitButtonFill.action.hex(pressed: true) == 0x1B46C8)
        #expect(KitButtonFill.consent.hex() == 0xB9500F)
        #expect(KitButtonFill.consent.hex(pressed: true) == 0x8F3C09)
    }

    @Test("Each text token reaches 4.5:1 on each of its surfaces in light and in dark [control:kit-text-contrast]")
    func standardPaletteMeetsTextContrast() {
        #expect(KitContrast.failures(in: .standard).isEmpty)
    }

    @Test("A text token set to its card color fails on the card in light and in dark [control:kit-contrast-negative]")
    func textTokenEqualToCardColorFails() {
        var palette = KitPalette.standard
        palette.textPrimary = palette.card

        let cardFailures = KitContrast.failures(in: palette).filter { $0.surface == .card }

        #expect(cardFailures == [
            KitContrastFailure(text: .primary, surface: .card, appearance: .light, ratio: 1),
            KitContrastFailure(text: .primary, surface: .card, appearance: .dark, ratio: 1)
        ])
    }

    @Test(
        "The contrast ratio matches the WCAG reference values around the 4.5 limit",
        arguments: [
            ReferencePair(text: 0x000000, surface: 0xFFFFFF, expectedRatio: 21.0),
            ReferencePair(text: 0xFFFFFF, surface: 0x767676, expectedRatio: 4.54),
            ReferencePair(text: 0x777777, surface: 0xFFFFFF, expectedRatio: 4.48)
        ]
    )
    func ratioMatchesReferenceValues(pair: ReferencePair) {
        let ratio = KitContrast.ratio(KitRGB(hex: pair.text), KitRGB(hex: pair.surface))

        #expect(abs(ratio - pair.expectedRatio) < 0.005)
    }
}
