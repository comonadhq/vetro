import Testing
import UIKit
@testable import VetroClient

@MainActor
struct RenderedPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ view: UIView) throws {
        let image = try #require(renderedImage(of: view, scale: 1).cgImage)
        try self.init(image)
    }

    init(_ image: CGImage) throws {
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context != nil
        }
        try #require(isDrawn)
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    func color(x: Int, y: Int) -> [Int] {
        let start = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return bytes[start ..< start + 3].map(Int.init)
    }

    func difference(from color: [Int], x: Int, y: Int) -> Int {
        zip(self.color(x: x, y: y), color).map { abs($0 - $1) }.reduce(0, +)
    }

    func edges(atHeight y: Int) throws -> ClosedRange<Int> {
        let drawn = drawnColumns(atHeight: y, by: 16)
        return try #require(drawn.first) ... #require(drawn.last)
    }

    func drawnColumns(atHeight y: Int, by least: Int) -> [Int] {
        let ground = color(x: 1, y: y)
        return (0 ..< width).filter { difference(from: ground, x: $0, y: y) > least }
    }

    func ink(inRows rows: Range<Int>) -> Int {
        rows.reduce(0) { sum, y in
            let ground = color(x: 1, y: y)
            return (0 ..< width).reduce(sum) { $0 + difference(from: ground, x: $1, y: y) }
        }
    }
}

extension UIView {
    var firstScrollView: UIScrollView? {
        self as? UIScrollView ?? subviews.lazy.compactMap(\.firstScrollView).first
    }
}

extension UIScrollView {
    var hiddenHeight: CGFloat {
        contentSize.height + adjustedContentInset.top + adjustedContentInset.bottom - bounds.height
    }

    var lowestOffset: CGFloat {
        contentSize.height + adjustedContentInset.bottom - bounds.height
    }
}
