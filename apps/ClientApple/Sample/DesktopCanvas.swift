import CoreGraphics
import CoreText
import Foundation

extension CGColorSpace {
    static var picture: CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }
}

extension CGColor {
    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

struct SceneColors {
    let sky: UInt32
    let light: UInt32
    let near: UInt32
    let far: UInt32
}

struct DesktopCanvas {
    enum Weight: CGFloat {
        case regular = 0
        case medium = 0.23
        case semibold = 0.3
        case bold = 0.4
    }

    enum Scene: CaseIterable {
        case sea
        case forest
        case desert
        case snow
        case dusk
        case field

        var colors: SceneColors {
            switch self {
            case .sea: SceneColors(sky: 0x7CC4F2, light: 0xFFE9C9, near: 0x1D6FA8, far: 0x4FA6CF)
            case .forest: SceneColors(sky: 0xBFE3D0, light: 0xF4F7E4, near: 0x1F5B3F, far: 0x4E8F68)
            case .desert: SceneColors(sky: 0xF7C98B, light: 0xFFF0D6, near: 0xB5562B, far: 0xDD8A4C)
            case .snow: SceneColors(sky: 0xA9C7E8, light: 0xFFFFFF, near: 0x7E9CC2, far: 0xDCE8F5)
            case .dusk: SceneColors(sky: 0x3B2F74, light: 0xF59E8B, near: 0x1D1845, far: 0x65479A)
            case .field: SceneColors(sky: 0x9BD3F5, light: 0xFFF7D1, near: 0x5E9A3A, far: 0x9CC55A)
            }
        }
    }

    let context: CGContext

    func fill(_ rect: CGRect, _ color: CGColor, radius: CGFloat = 0) {
        context.setFillColor(color)
        context.addPath(rounded(rect, radius))
        context.fillPath()
    }

    func fill(_ rect: CGRect, from top: CGColor, to bottom: CGColor, radius: CGFloat = 0, endY: CGFloat = 1) {
        let colors = [top, bottom] as CFArray
        guard let gradient = CGGradient(colorsSpace: .picture, colors: colors, locations: nil) else {
            return
        }
        context.saveGState()
        context.addPath(rounded(rect, radius))
        context.clip()
        context.drawLinearGradient(
            gradient,
            start: rect.origin,
            end: CGPoint(x: rect.minX, y: rect.minY + rect.height * endY),
            options: [.drawsAfterEndLocation]
        )
        context.restoreGState()
    }

    func shadowed(_ rect: CGRect, radius: CGFloat, _ color: CGColor) {
        context.saveGState()
        let scale = abs(context.ctm.a)
        context.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 38 * scale, color: .rgb(0, 0.42))
        fill(rect, color, radius: radius)
        context.restoreGState()
    }

    func circle(center: CGPoint, radius: CGFloat, _ color: CGColor) {
        context.setFillColor(color)
        context.fillEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
    }

    func clip(to window: CGRect, below top: CGFloat, radius: CGFloat) {
        let visible = CGRect(x: window.minX, y: window.minY + top, width: window.width, height: window.height - top)
        context.addPath(rounded(window, radius))
        context.clip()
        context.clip(to: visible)
    }

    func windowButtons(at first: CGPoint) {
        for (index, color) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
            circle(center: CGPoint(x: first.x + CGFloat(index) * 21, y: first.y), radius: 6.5, .rgb(color))
        }
    }

    func hill(at y: CGFloat, height: CGFloat, shift: CGFloat, area size: CGSize, _ color: CGColor) {
        context.beginPath()
        context.move(to: CGPoint(x: 0, y: size.height))
        for x in stride(from: CGFloat(0), to: size.width + 8, by: 8) {
            let wave = sin(x / 210 + shift) * 0.6 + sin(x / 97 + shift * 2.1) * 0.4
            context.addLine(to: CGPoint(x: x, y: y - wave * height))
        }
        context.addLine(to: CGPoint(x: size.width, y: size.height))
        context.closePath()
        context.setFillColor(color)
        context.fillPath()
    }

    func landscape(in rect: CGRect, _ scene: Scene) {
        let colors = scene.colors
        context.saveGState()
        context.addPath(rounded(rect, 10))
        context.clip()
        fill(rect, from: .rgb(colors.sky), to: .rgb(colors.light), endY: 0.7)
        circle(
            center: CGPoint(x: rect.minX + rect.width * 0.74, y: rect.minY + rect.height * 0.3),
            radius: rect.height * 0.1,
            .rgb(0xFFFFFF, 0.85)
        )
        for (level, color) in [(0.62, colors.far), (0.78, colors.near)] {
            context.beginPath()
            context.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            for step in 0 ... 40 {
                let share = CGFloat(step) / 40
                let wave = sin(share * 7 + level * 9) * 0.07
                context.addLine(to: CGPoint(
                    x: rect.minX + rect.width * share,
                    y: rect.minY + rect.height * (level - wave)
                ))
            }
            context.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            context.closePath()
            context.setFillColor(.rgb(color))
            context.fillPath()
        }
        context.restoreGState()
    }

    func checkbox(at point: CGPoint, isOn: Bool) {
        let box = CGRect(x: point.x, y: point.y + 1, width: 22, height: 22)
        fill(box, isOn ? .rgb(0x2F7BF6) : .rgb(0xD6D8DF), radius: 7)
        guard isOn else {
            fill(box.insetBy(dx: 2, dy: 2), .rgb(0xFFFFFF), radius: 5)
            return
        }
        context.setStrokeColor(.rgb(0xFFFFFF))
        context.setLineWidth(2.6)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: box.minX + 6, y: box.midY + 0.5))
        context.addLine(to: CGPoint(x: box.minX + 9.8, y: box.midY + 4.5))
        context.addLine(to: CGPoint(x: box.minX + 16.5, y: box.midY - 4.5))
        context.strokePath()
    }

    func icon(in rect: CGRect, from top: CGColor, to bottom: CGColor, glyph: Int) {
        fill(rect, from: top, to: bottom, radius: 12)
        let mark = CGColor.rgb(0xFFFFFF, 0.92)
        switch glyph % 4 {
        case 0:
            for line in 0 ..< 3 {
                let bar = CGRect(x: rect.minX + 13, y: rect.minY + 15 + CGFloat(line) * 8, width: 24, height: 3.6)
                fill(bar, mark, radius: 1.8)
            }
        case 1: circle(center: CGPoint(x: rect.midX, y: rect.midY), radius: 10, mark)
        case 2: fill(rect.insetBy(dx: 15, dy: 15), mark, radius: 5)
        default:
            for bar in 0 ..< 3 {
                let height = 10 + CGFloat(bar) * 6
                let x = rect.minX + 13 + CGFloat(bar) * 9
                fill(CGRect(x: x, y: rect.maxY - 14 - height, width: 6, height: height), mark, radius: 2)
            }
        }
    }

    @discardableResult
    func text(
        _ value: String,
        at point: CGPoint,
        size: CGFloat,
        weight: Weight = .regular,
        _ color: CGColor = .rgb(0x1C1C21),
        isCentered: Bool = false
    ) -> CGFloat {
        guard let line = Self.line(value, size: size, weight: weight, color) else {
            return 0
        }
        var ascent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, nil, nil)
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let x = isCentered ? point.x - width / 2 : point.x
        context.textPosition = CGPoint(x: x, y: point.y + ascent)
        CTLineDraw(line, context)
        context.restoreGState()
        return width
    }

    static func width(of value: String, size: CGFloat, weight: Weight = .regular) -> CGFloat {
        line(value, size: size, weight: weight, .rgb(0)).map { CTLineGetTypographicBounds($0, nil, nil, nil) } ?? 0
    }

    static func lines(of value: String, size: CGFloat, width: CGFloat) -> [String] {
        guard Self.width(of: value, size: size) > width else {
            return [value]
        }
        let attributes = [kCTFontAttributeName: font(size: size, weight: .regular)] as CFDictionary
        let text = value as NSString
        guard let attributed = CFAttributedStringCreate(nil, text, attributes) else {
            return [value]
        }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var lines: [String] = []
        var start = 0
        while start < text.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, width))
            lines.append(text.substring(with: NSRange(location: start, length: count)))
            start += count
        }
        return lines
    }

    private static func font(size: CGFloat, weight: Weight) -> CTFont {
        let system = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let traits = [kCTFontTraitsAttribute: [kCTFontWeightTrait: weight.rawValue]] as CFDictionary
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system), traits)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    private static func line(_ value: String, size: CGFloat, weight: Weight, _ color: CGColor) -> CTLine? {
        let attributes = [
            kCTFontAttributeName: font(size: size, weight: weight),
            kCTForegroundColorAttributeName: color
        ] as CFDictionary
        return CFAttributedStringCreate(nil, value as CFString, attributes).map(CTLineCreateWithAttributedString)
    }

    private func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}
