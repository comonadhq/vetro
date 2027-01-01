import SwiftUI

enum KitAppearance: CaseIterable, Sendable {
    case light
    case dark
}

struct KitTone: Equatable, Sendable {
    let light: KitRGB
    let dark: KitRGB

    init(light: UInt32, dark: UInt32) {
        self.light = KitRGB(hex: light)
        self.dark = KitRGB(hex: dark)
    }

    func rgb(in appearance: KitAppearance) -> KitRGB {
        switch appearance {
        case .light: light
        case .dark: dark
        }
    }

    var color: Color {
        #if os(macOS)
            Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let rgb = rgb(in: isDark ? .dark : .light)
                return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
            })
        #else
            Color(uiColor: UIColor { traits in
                let rgb = rgb(in: traits.userInterfaceStyle == .dark ? .dark : .light)
                return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
            })
        #endif
    }
}

extension KitTone {
    static let cobalt = KitTone(light: KitButtonFill.action.hex(), dark: 0x8AAEFF)
    static let copper = KitTone(light: KitButtonFill.consent.hex(), dark: 0xFFA95E)
    static let action = KitTone(light: 0x1B46C8, dark: 0x8AAEFF)
    static let consent = KitTone(light: 0x994309, dark: 0xFFA95E)
    static let ready = KitTone(light: 0x1A6C39, dark: 0x6FCF8E)
    static let caution = KitTone(light: 0x835200, dark: 0xFEC85A)
}

enum KitSurfaceToken: CaseIterable, Sendable {
    case canvas
    case card
    case badge
    case barButton
}

enum KitTextToken: CaseIterable, Sendable {
    case primary
    case secondary
    case badge
    case barGlyph
    case action
    case consent
    case ready
    case caution
    case destructive

    var surfaces: [KitSurfaceToken] {
        switch self {
        case .primary, .secondary, .action, .consent, .ready, .caution, .destructive: KitSurfaceToken.allCases
        case .badge: [.badge]
        case .barGlyph: [.barButton]
        }
    }
}

struct KitPalette: Sendable {
    var canvas: KitTone
    var card: KitTone
    var divider: KitTone
    var badge: KitTone
    var barButton: KitTone
    var textPrimary: KitTone
    var textSecondary: KitTone
    var textBadge: KitTone
    var textBarGlyph: KitTone
    var textAction: KitTone
    var textConsent: KitTone
    var textReady: KitTone
    var textCaution: KitTone
    var textDestructive: KitTone

    func tone(of surface: KitSurfaceToken) -> KitTone {
        switch surface {
        case .canvas: canvas
        case .card: card
        case .badge: badge
        case .barButton: barButton
        }
    }

    func tone(of text: KitTextToken) -> KitTone {
        switch text {
        case .primary: textPrimary
        case .secondary: textSecondary
        case .badge: textBadge
        case .barGlyph: textBarGlyph
        case .action: textAction
        case .consent: textConsent
        case .ready: textReady
        case .caution: textCaution
        case .destructive: textDestructive
        }
    }

    static let standard = KitPalette(
        canvas: KitTone(light: 0xF4F3EF, dark: 0x0C0D10),
        card: KitTone(light: 0xFFFFFF, dark: 0x1A1B20),
        divider: KitTone(light: 0xDEDCD5, dark: 0x2E3138),
        badge: KitTone(light: 0xE9E7E1, dark: 0x2C2E35),
        barButton: KitTone(light: 0xFFFFFF, dark: 0x282A31),
        textPrimary: KitTone(light: 0x16171A, dark: 0xF4F3F0),
        textSecondary: KitTone(light: 0x5B5D64, dark: 0xA1A4AC),
        textBadge: KitTone(light: 0x3F4147, dark: 0xD2D3D6),
        textBarGlyph: KitTone(light: 0x16171A, dark: 0xF4F3F0),
        textAction: .action,
        textConsent: .consent,
        textReady: .ready,
        textCaution: .caution,
        textDestructive: KitTone(light: 0xB8261C, dark: 0xFF7F75)
    )
}
