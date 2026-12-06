import CoreGraphics

enum DeckPalette {
    static let keyboardPanel = KitTone(light: 0xD2D5DC, dark: 0x1A1B20)
    static let key = KitTone(light: 0xFFFFFF, dark: 0x4A4C54)
    static let specialKey = KitTone(light: 0xADB2BD, dark: 0x2E3037)
    static let keyShadow = KitTone(light: 0x8E939E, dark: 0x0B0C0E)
    static let trackpad = KitTone(light: 0x2A2C33, dark: 0x202127)
}

enum DeckMetrics {
    static let barHeight: CGFloat = 44
    static let spacing: CGFloat = 6
    static let barSpacing: CGFloat = 8
    static let centerSlotWidth: CGFloat = 56
    static let panelRadius: CGFloat = 20
    private static let minimumBarHeight: CGFloat = 24

    static func barHeight(forDeckHeight height: CGFloat) -> CGFloat {
        min(barHeight, max(minimumBarHeight, floor(height / 3)))
    }
}
