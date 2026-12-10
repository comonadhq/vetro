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
    static let barSpacing: CGFloat = 6
    static let clusterGap: CGFloat = 12
    static let centerGap: CGFloat = 8
    static let signInMaxWidth: CGFloat = 260
    static let inputSwitchInset: CGFloat = 3
    static let inputSwitchSegmentSpacing: CGFloat = 2
    static let panelRadius: CGFloat = 20
    private static let minimumBarHeight: CGFloat = 24
    private static let inputSwitchAspect: CGFloat = 1.1
    private static let zoomAspect: CGFloat = 1.2

    static func barHeight(forDeckHeight height: CGFloat) -> CGFloat {
        min(barHeight, max(minimumBarHeight, floor(height / 3)))
    }

    static func inputSwitchSegmentSize(forBarHeight height: CGFloat) -> CGSize {
        let segmentHeight = max(1, height - inputSwitchInset * 2)
        return CGSize(width: segmentHeight * inputSwitchAspect, height: segmentHeight)
    }

    static func zoomWidth(forBarHeight height: CGFloat) -> CGFloat {
        height * zoomAspect
    }

    static func minimumWidth(of bar: DeckBar, barHeight: CGFloat) -> CGFloat {
        let leadingWidth = clusterWidth(bar.leading, barHeight: barHeight)
        let trailingWidth = clusterWidth(bar.trailing, barHeight: barHeight)
        guard !bar.center.isEmpty else {
            return leadingWidth + clusterGap + trailingWidth
        }
        let centerWidth = clusterWidth(bar.center, barHeight: barHeight)
        return leadingWidth + centerGap + centerWidth + centerGap + trailingWidth
    }

    private static func clusterWidth(_ items: [DeckBarItem], barHeight: CGFloat) -> CGFloat {
        let widths = items.compactMap { renderedWidth(of: $0, barHeight: barHeight) }
        return widths.reduce(0, +) + barSpacing * CGFloat(max(0, widths.count - 1))
    }

    private static func renderedWidth(of item: DeckBarItem, barHeight: CGFloat) -> CGFloat? {
        switch item {
        case .shortcutSlot:
            nil
        case .more, .action(.dictation), .action(.displayFocus), .action(.hideDeck), .action(.inputCheck),
             .action(.connectionCheck):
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
