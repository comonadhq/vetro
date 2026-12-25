import Testing
import UIKit
@testable import VetroClient

@Suite("The Tip of the Arrow")
@MainActor
struct ArrowTipTests {
    @Test("The tip of the arrow is on the place that Vetro clicks [control:client-arrow-tip]")
    func tipIsOnTheClick() throws {
        let click = CGPoint(x: 40, y: 40)
        let arrow = PredictedCursorIndicatorUIView(frame: CGRect(x: 26, y: 26, width: 28, height: 28))
        let page = UIView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        page.addSubview(arrow)
        page.layoutIfNeeded()

        let found = try tip(of: page)
        let tip = try #require(found)

        #expect(abs(tip.x - click.x) <= 1)
        #expect(abs(tip.y - click.y) <= 1)
    }

    private func tip(of page: UIView) throws -> CGPoint? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        let image = UIGraphicsImageRenderer(size: page.bounds.size, format: format).image { context in
            page.layer.render(in: context.cgContext)
        }
        let picture = try #require(image.cgImage)
        let (width, height) = (picture.width, picture.height)
        var alpha = [UInt8](repeating: 0, count: width * height)
        let context = try #require(CGContext(
            data: &alpha,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let solid = alpha.indices.filter { alpha[$0] > 200 }.map { (x: $0 % width, y: $0 / width) }
        return solid.min { $0.x + $0.y < $1.x + $1.y }.map { place in
            CGPoint(x: CGFloat(place.x) / format.scale, y: CGFloat(place.y) / format.scale)
        }
    }
}
