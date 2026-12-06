import Foundation

struct KitContrastFailure: Equatable, Sendable {
    let text: KitTextToken
    let surface: KitSurfaceToken
    let appearance: KitAppearance
    let ratio: Double
}

enum KitContrast {
    static let minimumTextRatio = 4.5

    static func ratio(_ first: KitRGB, _ second: KitRGB) -> Double {
        let lighter = max(first.relativeLuminance, second.relativeLuminance)
        let darker = min(first.relativeLuminance, second.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func failures(in palette: KitPalette) -> [KitContrastFailure] {
        KitTextToken.allCases.flatMap { text in
            text.surfaces.flatMap { surface in
                KitAppearance.allCases.compactMap { appearance in
                    let measured = ratio(
                        palette.tone(of: text).rgb(in: appearance),
                        palette.tone(of: surface).rgb(in: appearance)
                    )
                    guard measured < minimumTextRatio else {
                        return nil
                    }
                    return KitContrastFailure(text: text, surface: surface, appearance: appearance, ratio: measured)
                }
            }
        }
    }
}

private extension KitRGB {
    var relativeLuminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}
