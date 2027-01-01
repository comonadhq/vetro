import Testing
@testable import VetroClient

@Suite("Client kit color tokens")
struct ClientKitTokensTests {
    @Test("Navigation and consent keep readable white labels while pressed")
    func actionFills() {
        for role in KitButtonFill.allCases {
            for pressed in [false, true] {
                let background = KitRGB(hex: role.hex(pressed: pressed))
                #expect(KitContrast.ratio(KitRGB(hex: 0xFFFFFF), background) >= KitContrast.minimumTextRatio)
            }
        }
    }

    @Test("Each text token reaches 4.5:1 on each of its surfaces in light and in dark [control:kit-text-contrast]")
    func standardPaletteMeetsTextContrast() {
        #expect(KitContrast.failures(in: .standard).isEmpty)
    }
}
