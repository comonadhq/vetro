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
    static let clusterGap: CGFloat = 16
    static let signInMaxWidth: CGFloat = 260
    static let inputSwitchInset: CGFloat = 3
    static let inputSwitchSegmentSpacing: CGFloat = 2
    static let panelRadius: CGFloat = 20
    private static let minimumBarHeight: CGFloat = 24
    private static let wideItemAspect: CGFloat = 1.3

    static func barHeight(forDeckHeight height: CGFloat) -> CGFloat {
        min(barHeight, max(minimumBarHeight, floor(height / 3)))
    }

    static func inputSwitchSegmentSize(forBarHeight height: CGFloat) -> CGSize {
        let segmentHeight = max(1, height - inputSwitchInset * 2)
        return CGSize(width: segmentHeight * wideItemAspect, height: segmentHeight)
    }

    static func zoomWidth(forBarHeight height: CGFloat) -> CGFloat {
        height * wideItemAspect
    }

    static func minimumWidth(of bar: DeckBar, barHeight: CGFloat) -> CGFloat {
        clusterWidth(bar.leading, barHeight: barHeight) + clusterGap + clusterWidth(bar.trailing, barHeight: barHeight)
    }

    private static func clusterWidth(_ items: [DeckBarItem], barHeight: CGFloat) -> CGFloat {
        let widths = items.compactMap { renderedWidth(of: $0, barHeight: barHeight) }
        return widths.reduce(0, +) + barSpacing * CGFloat(max(0, widths.count - 1))
    }

    private static func renderedWidth(of item: DeckBarItem, barHeight: CGFloat) -> CGFloat? {
        switch item {
        case .shortcutSlot:
            nil
        case .more, .action(.displayFocus), .action(.hideDeck), .action(.inputCheck),
             .action(.connectionCheck), .action(.disconnect):
            barHeight
        case .action(.inputSwitch):
            inputSwitchSegmentSize(forBarHeight: barHeight).width * 2 + inputSwitchSegmentSpacing + inputSwitchInset * 2
        case .action(.zoom):
            zoomWidth(forBarHeight: barHeight)
        case .action(.signIn):
            signInMaxWidth
        }
    }
}
