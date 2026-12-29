import SwiftUI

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

enum KitButtonFill: CaseIterable, Sendable {
    case action
    case consent

    func hex(pressed: Bool = false) -> UInt32 {
        switch self {
        case .action: pressed ? 0x2055B6 : 0x2F6FE4
        case .consent: pressed ? 0x8F3C09 : 0xB9500F
        }
    }

    func color(pressed: Bool = false) -> Color {
        KitRGB(hex: hex(pressed: pressed)).color
    }
}

enum KitTint: CaseIterable, Sendable {
    case gray
    case blue
    case indigo
    case green
    case caution
    case purple
    case teal
    case red

    var color: Color {
        let rgb = switch self {
        case .gray: KitRGB(hex: 0x7C818C)
        case .blue: KitRGB(hex: KitButtonFill.action.hex())
        case .indigo: KitRGB(hex: 0x5856D6)
        case .green: KitRGB(hex: 0x2E9E57)
        case .caution: KitRGB(hex: 0x966000)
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

extension KitTone {
    static let cobalt = KitTone(light: KitButtonFill.action.hex(), dark: 0x8AAEFF)
    static let copper = KitTone(light: KitButtonFill.consent.hex(), dark: 0xFFA95E)
    static let action = KitTone(light: 0x1F5FD1, dark: 0x6FA8FF)
    static let caution = KitTone(light: 0x835200, dark: 0xFEC85A)
}
