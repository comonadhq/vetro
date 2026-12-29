import CoreGraphics

struct VisionDetail {
    let image: CGImage
    private let crop: CGRect
    private let bounds: CGRect
    private let proposed: CGRect

    init?(_ source: CGImage, around region: CGRect) {
        bounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        proposed = region.applying(CGAffineTransform(scaleX: bounds.width, y: bounds.height))
        let side = max(64, 1.4 * max(proposed.width, proposed.height))
        crop = CGRect(
            x: proposed.midX - side / 2,
            y: proposed.midY - side / 2,
            width: side,
            height: side
        ).intersection(bounds).integral
        guard crop.width >= 32, crop.height >= 32, let image = source.cropping(to: crop) else { return nil }
        self.image = image
    }

    func outline() throws -> CGRect? {
        let width = image.width
        let height = image.height
        guard max(width, height) <= 512 else { return nil }
        let pixels = try VisionPrompt.rgb(image)
        var columns = Array(repeating: false, count: width)
        var rows = Array(repeating: false, count: height)
        var count = 0
        for y in 0 ..< height {
            try Task.checkCancellation()
            for x in 0 ..< width {
                let offset = 3 * (y * width + x)
                let distance = max(
                    abs(Int(pixels[offset]) - Int(pixels[0])),
                    abs(Int(pixels[offset + 1]) - Int(pixels[1])),
                    abs(Int(pixels[offset + 2]) - Int(pixels[2]))
                )
                if min(x, y, width - x - 1, height - y - 1) < 2, distance > 32 { return nil }
                if distance < 64 { continue }
                rows[y] = true
                columns[x] = true
                count += 1
            }
        }
        guard count >= width * height / 40,
              let horizontal = Self.span(columns), let vertical = Self.span(rows) else { return nil }
        let ink = CGRect(
            x: horizontal.lowerBound,
            y: vertical.lowerBound,
            width: horizontal.count,
            height: vertical.count
        )
        .offsetBy(dx: crop.minX, dy: crop.minY)
        let overlap = ink.intersection(proposed)
        guard !overlap.isNull, overlap.width * overlap.height >= 0.25 * max(
            ink.width * ink.height, proposed.width * proposed.height
        ) else { return nil }
        return ink.applying(CGAffineTransform(scaleX: 1 / bounds.width, y: 1 / bounds.height))
    }

    private static func span(_ occupied: [Bool]) -> ClosedRange<Int>? {
        guard let first = occupied.firstIndex(of: true), let last = occupied.lastIndex(of: true),
              last - first > 4 else { return nil }
        var gap = 0
        for present in occupied[first ... last] {
            gap = present ? 0 : gap + 1
            if gap > max(2, (last - first) / 10) { return nil }
        }
        return first ... last
    }
}
