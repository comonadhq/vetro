import SwiftUI
import UIKit

struct KitRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue)
    }
}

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
        Color(uiColor: UIColor { traits in
            let rgb = rgb(in: traits.userInterfaceStyle == .dark ? .dark : .light)
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }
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
    case destructive

    var surfaces: [KitSurfaceToken] {
        switch self {
        case .primary, .secondary: [.canvas, .card, .barButton]
        case .action: [.canvas, .card, .barButton, .badge]
        case .destructive: [.canvas, .card]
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
        case .destructive: textDestructive
        }
    }

    static let standard = KitPalette(
        canvas: KitTone(light: 0xF2F3F7, dark: 0x0E0F12),
        card: KitTone(light: 0xFFFFFF, dark: 0x1C1D22),
        divider: KitTone(light: 0xDCDEE5, dark: 0x30323A),
        badge: KitTone(light: 0xE7E9EF, dark: 0x2F3139),
        barButton: KitTone(light: 0xFFFFFF, dark: 0x2A2C33),
        textPrimary: KitTone(light: 0x15171C, dark: 0xF3F4F7),
        textSecondary: KitTone(light: 0x5E6370, dark: 0x9EA3AE),
        textBadge: KitTone(light: 0x3E4350, dark: 0xD0D3DA),
        textBarGlyph: KitTone(light: 0x15171C, dark: 0xF3F4F7),
        textAction: KitTone(light: 0x1F5FD1, dark: 0x6FA8FF),
        textDestructive: KitTone(light: 0xC4281C, dark: 0xFF7A70)
    )
}

enum KitTint: CaseIterable, Sendable {
    case gray
    case blue
    case indigo
    case green
    case orange
    case purple
    case teal
    case red

    var color: Color {
        let rgb = switch self {
        case .gray: KitRGB(hex: 0x7C818C)
        case .blue: KitRGB(hex: 0x2F6FE4)
        case .indigo: KitRGB(hex: 0x5856D6)
        case .green: KitRGB(hex: 0x2E9E57)
        case .orange: KitRGB(hex: 0xD4650F)
        case .purple: KitRGB(hex: 0x9B4FD8)
        case .teal: KitRGB(hex: 0x1E93A8)
        case .red: KitRGB(hex: 0xE0453A)
        }
        return rgb.color
    }

    var solid: Color {
        color.mix(with: .black, by: 0.2)
    }
}
