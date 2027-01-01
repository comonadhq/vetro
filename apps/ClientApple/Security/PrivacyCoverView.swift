import AVFoundation
import CoreImage
import SwiftUI
import UIKit

struct PrivacyFrost: Equatable {
    static let veil = 0.35

    let cells: FrostCells
    let image: CGImage

    init?(_ cells: FrostCells) {
        guard let image = Self.picture(of: cells) else {
            return nil
        }
        self.cells = cells
        self.image = image
    }

    static func == (left: Self, right: Self) -> Bool {
        left.cells == right.cells
    }

    private static func picture(of cells: FrostCells) -> CGImage? {
        let enlarged = cells.enlarged(by: 12)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(enlarged.pixels) as CFData)
        else {
            return nil
        }
        return CGImage(
            width: enlarged.width,
            height: enlarged.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: enlarged.width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

@MainActor
enum PrivacyFrostSampler {
    private static let pointsPerCell = 8
    private static let darkest = 12
    private static let pictureContext = CIContext(options: [.cacheIntermediates: false])

    static func frost(of window: UIView, cells: Int, picture: AVSampleBufferDisplayLayer?) -> PrivacyFrost? {
        let size = window.bounds.size
        let short = min(size.width, size.height)
        guard cells > 0, short > 0 else {
            return nil
        }
        let columns = max(1, Int((size.width / short * CGFloat(cells)).rounded()))
        let rows = max(1, Int((size.height / short * CGFloat(cells)).rounded()))
        let width = columns * pointsPerCell
        let height = rows * pointsPerCell
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        defer { pixels.withUnsafeMutableBytes { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  )
            else {
                return false
            }
            context.interpolationQuality = .medium
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            let area = CGRect(x: 0, y: 0, width: width, height: height)
            guard window.drawHierarchy(in: area, afterScreenUpdates: false) else {
                return false
            }
            let scale = CGSize(width: area.width / size.width, height: area.height / size.height)
            if let picture, let place = visiblePlace(of: picture, in: window, scale: scale),
               isEmpty(place, in: buffer, width: width, height: height) {
                draw(picture, in: window, scale: scale, clippedTo: place, on: context)
            }
            return true
        }
        guard isDrawn else {
            return nil
        }
        return FrostCells(averaging: pixels, width: width, height: height, columns: columns, rows: rows)
            .flatMap(PrivacyFrost.init)
    }

    private static func visiblePlace(of layer: CALayer, in window: UIView, scale: CGSize) -> CGRect? {
        guard layer.superlayer != nil else {
            return nil
        }
        var place = layer.convert(layer.bounds, to: window.layer)
        var above = layer.superlayer
        while let current = above, current !== window.layer {
            if current.masksToBounds {
                place = place.intersection(current.convert(current.bounds, to: window.layer))
            }
            above = current.superlayer
        }
        place = place.intersection(window.bounds)
        return place.isEmpty ? nil : place.applying(CGAffineTransform(scaleX: scale.width, y: scale.height))
    }

    private static func isEmpty(
        _ place: CGRect,
        in pixels: UnsafeMutableRawBufferPointer,
        width: Int,
        height: Int
    ) -> Bool {
        let inner = place.insetBy(dx: place.width / 8, dy: place.height / 8).integral
        let rows = max(0, Int(inner.minY)) ..< max(0, min(height, Int(inner.maxY)))
        let columns = max(0, Int(inner.minX)) ..< max(0, min(width, Int(inner.maxX)))
        return rows.allSatisfy { row in
            columns.allSatisfy { column in
                let point = (row * width + column) * 4
                return Int(pixels[point]) + Int(pixels[point + 1]) + Int(pixels[point + 2]) <= darkest
            }
        }
    }

    private static func draw(
        _ layer: AVSampleBufferDisplayLayer,
        in window: UIView,
        scale: CGSize,
        clippedTo place: CGRect,
        on context: CGContext
    ) {
        guard let buffer = layer.sampleBufferRenderer.displayedPixelBuffer() else {
            return
        }
        let frame = layer.convert(layer.bounds, to: window.layer)
            .applying(CGAffineTransform(scaleX: scale.width, y: scale.height))
        let full = CIImage(cvPixelBuffer: buffer)
        let small = full.transformed(by: CGAffineTransform(
            scaleX: frame.width / max(1, full.extent.width),
            y: frame.height / max(1, full.extent.height)
        ), highQualityDownsample: true)
        guard let image = pictureContext.createCGImage(small, from: small.extent.integral) else {
            return
        }
        context.saveGState()
        context.clip(to: place)
        UIImage(cgImage: image).draw(in: frame)
        context.restoreGState()
    }
}

final class PrivacyCoverView: UIView {
    private static let aboveEachPage: CGFloat = 1000
    private(set) var frost: PrivacyFrost?

    init(frame: CGRect, frost: PrivacyFrost?) {
        self.frost = frost
        super.init(frame: frame)
        let canvas = UIColor(KitPalette.standard.canvas.color)
        backgroundColor = canvas
        isOpaque = true
        layer.zPosition = Self.aboveEachPage
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isAccessibilityElement = false
        accessibilityViewIsModal = true
        guard let frost else {
            return
        }
        let picture = UIImageView(image: UIImage(cgImage: frost.image))
        let veil = UIView()
        veil.backgroundColor = canvas.withAlphaComponent(PrivacyFrost.veil)
        for view in [picture, veil] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    func showPlainPage() {
        frost = nil
        for view in subviews {
            view.removeFromSuperview()
        }
    }
}

extension EnvironmentValues {
    var hidesPrivacyShapes: Bool {
        accessibilityReduceTransparency || colorSchemeContrast == .increased
    }
}

struct PrivacyFrostView: View {
    let frost: PrivacyFrost?
    @Environment(\.hidesPrivacyShapes) private var hidesShapes

    var body: some View {
        let canvas = KitPalette.standard.canvas.color
        ZStack {
            canvas
            if let frost, !hidesShapes {
                Image(decorative: frost.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                canvas.opacity(PrivacyFrost.veil)
            }
        }
        .ignoresSafeArea()
    }
}
