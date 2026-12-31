import AppKit

let size = CGSize(width: 640, height: 400)
let scale: CGFloat = 2
let output = URL(filePath: CommandLine.arguments[1])

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func pane(_ corners: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: (corners[0].x + corners[1].x) / 2, y: (corners[0].y + corners[1].y) / 2))
    for index in corners.indices {
        path.addArc(
            tangent1End: corners[(index + 1) % corners.count],
            tangent2End: corners[(index + 2) % corners.count],
            radius: 22
        )
    }
    path.closeSubpath()
    return path
}

guard let context = CGContext(
    data: nil,
    width: Int(size.width * scale),
    height: Int(size.height * scale),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("no picture")
}

context.translateBy(x: 0, y: size.height * scale)
context.scaleBy(x: scale, y: -scale)
context.setFillColor(color(0xF4F3EF))
context.fill(CGRect(origin: .zero, size: size))

let left = pane([
    CGPoint(x: 62, y: 84), CGPoint(x: 246, y: 84), CGPoint(x: 290, y: 292), CGPoint(x: 106, y: 292)
])
let right = pane([
    CGPoint(x: 394, y: 84), CGPoint(x: 578, y: 84), CGPoint(x: 534, y: 292), CGPoint(x: 350, y: 292)
])
context.setFillColor(color(0xFFFFFF))
context.setStrokeColor(color(0xDEDCD5))
context.setLineWidth(1)
for shape in [left, right] {
    context.addPath(shape)
    context.drawPath(using: .fillStroke)
}

context.setStrokeColor(color(0x2F6FE4))
context.setLineWidth(4)
context.setLineCap(.round)
context.setLineJoin(.round)
context.move(to: CGPoint(x: 302, y: 188))
context.addLine(to: CGPoint(x: 338, y: 188))
context.move(to: CGPoint(x: 326, y: 176))
context.addLine(to: CGPoint(x: 338, y: 188))
context.addLine(to: CGPoint(x: 326, y: 200))
context.strokePath()

let graphics = NSGraphicsContext(cgContext: context, flipped: true)
NSGraphicsContext.current = graphics
let style = NSMutableParagraphStyle()
style.alignment = .center
NSAttributedString(string: "Drag Vetro to Applications", attributes: [
    .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
    .foregroundColor: NSColor(cgColor: color(0x16171A)) ?? .black,
    .paragraphStyle: style
]).draw(in: CGRect(x: 0, y: 330, width: size.width, height: 30))

guard let picture = context.makeImage() else {
    fatalError("no picture")
}

let bitmap = NSBitmapImageRep(cgImage: picture)
bitmap.size = size
guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("no picture")
}

try png.write(to: output)
