import Testing
@testable import VetroHost

@Suite("Host kit color tokens")
struct HostKitContrastTests {
    @Test("Consent and navigation stay distinct and keep readable white labels while pressed")
    func actionFills() throws {
        #expect(KitButtonRole.prominent.fill == .action)
        #expect(KitButtonRole.consent.fill == .consent)
        for role in [KitButtonRole.prominent, .consent] {
            let fill = try #require(role.fill)
            for pressed in [false, true] {
                let background = KitRGB(hex: fill.hex(pressed: pressed))
                #expect(KitContrast.ratio(KitRGB(hex: 0xFFFFFF), background) >= KitContrast.minimumTextRatio)
            }
        }
    }

    @Test("Each text token reaches 4.5:1 on each of its surfaces in light and dark")
    func eachTextTokenMeetsTextContrast() {
        #expect(KitContrast.failures(in: .standard).isEmpty)
    }
}
