import AppKit
import SwiftUI

struct KitRGB: Sendable {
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

struct KitTone: Sendable {
    let light: KitRGB
    let dark: KitRGB

    init(light: UInt32, dark: UInt32) {
        self.light = KitRGB(hex: light)
        self.dark = KitRGB(hex: dark)
    }

    var color: Color {
        let light = light
        let dark = dark
        return Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }
}

struct KitPalette: Sendable {
    var canvas: KitTone
    var card: KitTone
    var divider: KitTone
    var control: KitTone
    var textPrimary: KitTone
    var textSecondary: KitTone
    var textDestructive: KitTone
    var textCaution: KitTone

    static let standard = KitPalette(
        canvas: KitTone(light: 0xF2F3F7, dark: 0x0E0F12),
        card: KitTone(light: 0xFFFFFF, dark: 0x1C1D22),
        divider: KitTone(light: 0xDCDEE5, dark: 0x30323A),
        control: KitTone(light: 0xE7E9EF, dark: 0x2F3139),
        textPrimary: KitTone(light: 0x15171C, dark: 0xF3F4F7),
        textSecondary: KitTone(light: 0x5E6370, dark: 0x9EA3AE),
        textDestructive: KitTone(light: 0xB8261C, dark: 0xFF7A70),
        textCaution: KitTone(light: 0xA84A00, dark: 0xFF9F4A)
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
}
