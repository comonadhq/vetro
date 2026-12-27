import XCTest

struct PictureLightness {
    let darkest: Double
    let lightest: Double

    var difference: Double {
        lightest - darkest
    }

    var contrastRatio: Double {
        (pow(lightest, 2.2) + 0.05) / (pow(darkest, 2.2) + 0.05)
    }
}

@MainActor
extension XCTestCase {
    func uprightPicture(_ picture: UIImage) -> UIImage {
        UIGraphicsImageRenderer(size: picture.size, format: picture.imageRendererFormat).image { _ in
            picture.draw(at: .zero)
        }
    }

    func lightness(
        in area: CGRect,
        of picture: UIImage = XCUIScreen.main.screenshot().image
    ) throws -> PictureLightness {
        let image = picture.imageOrientation == .up ? picture : uprightPicture(picture)
        let pixels = area.applying(CGAffineTransform(scaleX: image.scale, y: image.scale)).integral
        let part = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
        var luma = [UInt8](repeating: 0, count: part.width * part.height)
        let context = try XCTUnwrap(CGContext(
            data: &luma,
            width: part.width,
            height: part.height,
            bitsPerComponent: 8,
            bytesPerRow: part.width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        return try PictureLightness(
            darkest: Double(XCTUnwrap(luma.min())) / 255,
            lightest: Double(XCTUnwrap(luma.max())) / 255
        )
    }
}
