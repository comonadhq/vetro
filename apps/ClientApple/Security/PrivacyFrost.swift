import Foundation

private let softCells = 24
private let strongCells = 8

func frostCells(_ strength: CoverStrength, zoom: Double) -> Int? {
    switch strength {
    case .plain:
        return nil
    case .strong:
        return strongCells
    case .soft:
        guard zoom.isFinite, zoom >= 1 else {
            return strongCells
        }
        return max(strongCells, Int(Double(softCells) / zoom))
    }
}

struct FrostCells: Equatable, Sendable {
    struct Picture: Equatable, Sendable {
        let width: Int
        let height: Int
        let pixels: [UInt8]
    }

    let columns: Int
    let rows: Int
    let colors: [SIMD3<Float>]

    init(columns: Int, rows: Int, colors: [SIMD3<Float>]) {
        self.columns = columns
        self.rows = rows
        self.colors = colors
    }

    init?(averaging pixels: [UInt8], width: Int, height: Int, columns: Int, rows: Int) {
        guard columns > 0, rows > 0, width >= columns, height >= rows, pixels.count == width * height * 4 else {
            return nil
        }
        let colors = pixels.withUnsafeBufferPointer { pixels in
            (0 ..< columns * rows).map { cell in
                let (row, column) = cell.quotientAndRemainder(dividingBy: columns)
                let lines = row * height / rows ..< (row + 1) * height / rows
                let points = column * width / columns ..< (column + 1) * width / columns
                var (red, green, blue) = (0, 0, 0)
                for y in lines {
                    var point = (y * width + points.lowerBound) * 4
                    let end = point + points.count * 4
                    while point < end {
                        red += Int(pixels[point])
                        green += Int(pixels[point + 1])
                        blue += Int(pixels[point + 2])
                        point += 4
                    }
                }
                return SIMD3(Float(red), Float(green), Float(blue)) / Float(lines.count * points.count * 255)
            }
        }
        self.init(columns: columns, rows: rows, colors: colors)
    }

    func enlarged(by scale: Int) -> Picture {
        let width = columns * scale
        let height = rows * scale
        let across = (0 ..< width).map { Self.spline(at: $0, scale: scale, count: columns) }
        let down = (0 ..< height).map { Self.spline(at: $0, scale: scale, count: rows) }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for channel in 0 ..< 3 {
            let wide = (0 ..< rows).flatMap { row in
                let line = colors[row * columns ..< (row + 1) * columns].map { $0[channel] }
                return across.map { $0.mix(line) }
            }
            for (y, parts) in down.enumerated() {
                pixels.withUnsafeMutableBufferPointer { pixels in
                    wide.withUnsafeBufferPointer { wide in
                        parts.fill(pixels, from: y * width * 4 + channel, with: wide, width: width)
                    }
                }
            }
        }
        return Picture(width: width, height: height, pixels: pixels)
    }

    private struct Spline {
        let places: [Int]
        let weights: [Float]

        func mix(_ line: [Float]) -> Float {
            line[places[0]] * weights[0] + line[places[1]] * weights[1]
                + line[places[2]] * weights[2] + line[places[3]] * weights[3]
        }

        func fill(
            _ pixels: UnsafeMutableBufferPointer<UInt8>,
            from start: Int,
            with lines: UnsafeBufferPointer<Float>,
            width: Int
        ) {
            let (a, b, c, d) = (places[0] * width, places[1] * width, places[2] * width, places[3] * width)
            let (first, second, third, fourth) = (weights[0], weights[1], weights[2], weights[3])
            var x = 0
            while x < width {
                let color = lines[a + x] * first + lines[b + x] * second + lines[c + x] * third + lines[d + x] * fourth
                pixels[start + x * 4] = UInt8(max(0, min(255, (color * 255).rounded())))
                x += 1
            }
        }
    }

    private static func spline(at point: Int, scale: Int, count: Int) -> Spline {
        let place = (Float(point) + 0.5) / Float(scale) - 0.5
        let first = place.rounded(.down)
        let t = place - first
        return Spline(
            places: (0 ..< 4).map { max(0, min(count - 1, Int(first) - 1 + $0)) },
            weights: [
                (1 - t) * (1 - t) * (1 - t) / 6,
                (3 * t * t * t - 6 * t * t + 4) / 6,
                (-3 * t * t * t + 3 * t * t + 3 * t + 1) / 6,
                t * t * t / 6
            ]
        )
    }
}
