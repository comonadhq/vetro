import CoreGraphics
import CoreText
import Foundation
import ImageIO

struct DeviceFrame {
    let device: Device
    let body: CGRect

    init(_ device: Device, width: CGFloat, screenAspect: CGFloat, middle: CGFloat, top: CGFloat) {
        self.device = device
        let edge = width * Self.edgeShare(device)
        let height = (width - edge * 2) / screenAspect + edge * 2
        body = CGRect(x: middle - width / 2, y: top, width: width, height: height)
    }

    var screen: CGRect {
        let edge = body.width * Self.edgeShare(device)
        return body.insetBy(dx: edge, dy: edge)
    }

    var bodyRadius: CGFloat {
        screenRadius + body.width * Self.edgeShare(device)
    }

    var screenRadius: CGFloat {
        body.width * (device == .phone ? 0.135 : device == .pad ? 0.022 : 0.05)
    }

    var pointSize: CGFloat {
        screen.width / (device == .phone ? 402 : device == .pad ? 1210 : 669)
    }

    var fingerRadius: CGFloat {
        screen.width * 0.06
    }

    func point(_ place: CGRect, x: CGFloat = 0.5, y: CGFloat = 0.5) -> CGPoint {
        let screen = screen
        return CGPoint(
            x: screen.minX + (place.minX + place.width * x) * screen.width,
            y: screen.minY + (place.minY + place.height * y) * screen.height
        )
    }

    func rect(_ place: CGRect) -> CGRect {
        let screen = screen
        return CGRect(
            x: screen.minX + place.minX * screen.width,
            y: screen.minY + place.minY * screen.height,
            width: place.width * screen.width,
            height: place.height * screen.height
        )
    }

    static func edgeShare(_ device: Device) -> CGFloat {
        device == .phone ? 0.03 : 0.02
    }
}

struct Palette {
    let top: CGColor
    let bottom: CGColor
    let glow: CGColor
    let title: CGColor
    let text: CGColor
    let edge: CGColor

    static func of(_ look: Look) -> Palette {
        switch look {
        case .light:
            Palette(
                top: .rgb(0xF7F9FE),
                bottom: .rgb(0xDCE5FA),
                glow: .rgb(0x3B82F6, 0.16),
                title: .rgb(0x0E1222),
                text: .rgb(0x4B5268),
                edge: .rgb(0x4A4C55)
            )
        case .dark:
            Palette(
                top: .rgb(0x0A0D17),
                bottom: .rgb(0x151E3A),
                glow: .rgb(0x60A5FA, 0.2),
                title: .rgb(0xF5F7FF),
                text: .rgb(0xAAB3CC),
                edge: .rgb(0x5B5E6B)
            )
        }
    }
}

struct Stage {
    let context: CGContext
    let size: CGSize
    let look: Look

    var canvas: DesktopCanvas {
        DesktopCanvas(context: context)
    }

    var palette: Palette {
        .of(look)
    }

    static func image(size: CGSize, look: Look, draw: (Stage) throws -> Void) throws -> CGImage {
        guard let context = Bitmap.context(on: nil, width: Int(size.width), height: Int(size.height)) else {
            throw MediaError(description: "no memory for a picture")
        }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        try draw(Stage(context: context, size: size, look: look))
        guard let image = context.makeImage() else {
            throw MediaError(description: "no memory for a picture")
        }
        return image
    }

    func draw(_ image: CGImage, in rect: CGRect, alpha: CGFloat = 1) {
        context.saveGState()
        context.setAlpha(alpha)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    func backdrop(glowAt middle: CGPoint) {
        canvas.fill(CGRect(origin: .zero, size: size), from: palette.top, to: palette.bottom)
        let colors = [palette.glow, palette.glow.copy(alpha: 0) ?? palette.glow] as CFArray
        guard let glow = CGGradient(colorsSpace: .picture, colors: colors, locations: nil) else {
            return
        }
        context.drawRadialGradient(
            glow,
            startCenter: middle,
            startRadius: 0,
            endCenter: middle,
            endRadius: max(size.width, size.height) * 0.52,
            options: []
        )
    }

    func device(_ frame: DeviceFrame, content: (Stage) throws -> Void) rethrows {
        canvas.shadowed(frame.body, radius: frame.bodyRadius, palette.edge)
        canvas.fill(frame.body.insetBy(dx: 1.5, dy: 1.5), .rgb(0x08080A), radius: frame.bodyRadius - 1.5)
        context.saveGState()
        context.addPath(CGPath(
            roundedRect: frame.screen,
            cornerWidth: frame.screenRadius,
            cornerHeight: frame.screenRadius,
            transform: nil
        ))
        context.clip()
        try content(self)
        context.restoreGState()
        guard frame.device == .phone else {
            return
        }
        let screen = frame.screen
        let island = CGSize(width: screen.width * 0.27, height: screen.width * 0.08)
        canvas.fill(
            CGRect(
                origin: CGPoint(x: screen.midX - island.width / 2, y: screen.minY + screen.width * 0.034),
                size: island
            ),
            .rgb(0),
            radius: island.height / 2
        )
    }

    static let widgetRadiusShare: CGFloat = 24 / 338

    func widget(_ image: CGImage, in rect: CGRect, radius: CGFloat) {
        canvas.shadowed(rect, radius: radius, .rgb(0xFFFFFF))
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        draw(image, in: rect)
        context.restoreGState()
    }

    func touch(at point: CGPoint, radius: CGFloat, strength: CGFloat) {
        guard strength > 0 else {
            return
        }
        canvas.circle(center: point, radius: radius * 1.5, .rgb(0x3B82F6, 0.22 * strength))
        canvas.circle(center: point, radius: radius, .rgb(0xFFFFFF, 0.88 * strength))
        canvas.circle(center: point, radius: radius * 0.86, .rgb(0x3B82F6, 0.82 * strength))
    }

    func trackpad(under finger: CGPoint, in area: CGRect, pointSize: CGFloat, strength: CGFloat) {
        let bounds = CGSize(width: area.width / pointSize, height: area.height / pointSize)
        var field = TrackpadDotField(bounds: bounds)
        field.previewTouch = CGPoint(x: (finger.x - area.minX) / pointSize, y: (finger.y - area.minY) / pointSize)
        for dot in field.visibleDots() {
            canvas.circle(
                center: CGPoint(
                    x: area.minX + dot.position.x * pointSize,
                    y: area.minY + dot.position.y * pointSize
                ),
                radius: 3 * dot.scale * pointSize,
                .rgb(0xFFFFFF, dot.opacity * strength)
            )
        }
        touch(at: finger, radius: 22 * pointSize, strength: strength)
    }

    func arrow(at point: CGPoint, height: CGFloat) {
        let outline: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0.84), CGPoint(x: 0.2, y: 0.66), CGPoint(x: 0.33, y: 0.97),
            CGPoint(x: 0.47, y: 0.91), CGPoint(x: 0.34, y: 0.61), CGPoint(x: 0.6, y: 0.61)
        ]
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.scaleBy(x: height, y: height)
        context.setShadow(offset: CGSize(width: 0, height: -height * 0.06), blur: height * 0.16, color: .rgb(0, 0.45))
        context.addLines(between: outline)
        context.closePath()
        context.setLineWidth(0.09)
        context.setLineJoin(.round)
        context.setStrokeColor(.rgb(0xFFFFFF))
        context.setFillColor(.rgb(0x101014))
        context.drawPath(using: .fillStroke)
        context.restoreGState()
    }

    func write(_ lines: [String], at point: CGPoint, style: TextStyle, alpha: CGFloat = 1) {
        context.saveGState()
        context.setAlpha(alpha)
        for (index, line) in lines.enumerated() {
            canvas.text(
                line,
                at: CGPoint(x: point.x, y: point.y + CGFloat(index) * style.size * style.spacing),
                size: style.size,
                weight: style.weight,
                style.isQuiet ? palette.text : palette.title,
                isCentered: style.isCentered
            )
        }
        context.restoreGState()
    }
}

struct TextStyle {
    var size: CGFloat
    var weight: DesktopCanvas.Weight = .bold
    var spacing: CGFloat = 1.16
    var isQuiet = false
    var isCentered = false
}

func saveWithNoAlpha(_ image: CGImage, to file: URL) throws {
    let context = CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: .picture,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )
    context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let flat = context?.makeImage() else {
        throw MediaError(description: "no memory for a picture")
    }
    try save(flat, to: file)
}

func save(_ image: CGImage, to file: URL) throws {
    guard let target = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else {
        throw MediaError(description: "cannot write \(file.path())")
    }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else {
        throw MediaError(description: "cannot write \(file.path())")
    }
}
