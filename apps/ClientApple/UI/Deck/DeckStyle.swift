import CoreGraphics

enum DeckPalette {
    static let keyboardPanel = KitTone(light: 0xD2D5DC, dark: 0x1A1B20)
    static let key = KitTone(light: 0xFFFFFF, dark: 0x4A4C54)
    static let specialKey = KitTone(light: 0xADB2BD, dark: 0x2E3037)
    static let keyShadow = KitTone(light: 0x8E939E, dark: 0x0B0C0E)
    private static let click = KitButtonFill.consent.hex()
    private static let pressed = KitButtonFill.consent.hex(pressed: true)
    static let clickKey = KitTone(light: click, dark: click)
    static let pressedClickKey = KitTone(light: pressed, dark: pressed)
    static let trackpad = KitTone(light: 0x2A2C33, dark: 0x202127)
}
