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
        var colors: [SIMD3<Float>] = []
        colors.reserveCapacity(columns * rows)
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                var sum = SIMD3<Float>.zero
                var count: Float = 0
                for y in row * height / rows ..< (row + 1) * height / rows {
                    for x in column * width / columns ..< (column + 1) * width / columns {
                        let point = (y * width + x) * 4
                        sum += SIMD3(Float(pixels[point]), Float(pixels[point + 1]), Float(pixels[point + 2]))
                        count += 1
                    }
                }
                colors.append(sum / (count * 255))
            }
        }
        self.init(columns: columns, rows: rows, colors: colors)
    }

    func enlarged(by scale: Int) -> Picture {
        let width = columns * scale
        let height = rows * scale
        let across = (0 ..< width).map { Self.spline(at: $0, scale: scale, count: columns) }
        let down = (0 ..< height).map { Self.spline(at: $0, scale: scale, count: rows) }
        var wide: [SIMD3<Float>] = []
        wide.reserveCapacity(width * rows)
        for row in 0 ..< rows {
            for parts in across {
                wide.append(parts.reduce(.zero) { $0 + colors[row * columns + $1.index] * $1.weight })
            }
        }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        for parts in down {
            for x in 0 ..< width {
                let color: SIMD3<Float> = parts.reduce(.zero) { $0 + wide[$1.index * width + x] * $1.weight }
                for channel in 0 ..< 3 {
                    pixels.append(UInt8(max(0, min(255, (color[channel] * 255).rounded()))))
                }
                pixels.append(255)
            }
        }
        return Picture(width: width, height: height, pixels: pixels)
    }

    private struct Part {
        let index: Int
        let weight: Float
    }

    private static func spline(at point: Int, scale: Int, count: Int) -> [Part] {
        let place = (Float(point) + 0.5) / Float(scale) - 0.5
        let first = place.rounded(.down)
        let t = place - first
        let weights: [Float] = [
            (1 - t) * (1 - t) * (1 - t) / 6,
            (3 * t * t * t - 6 * t * t + 4) / 6,
            (-3 * t * t * t + 3 * t * t + 3 * t + 1) / 6,
            t * t * t / 6
        ]
        return weights.enumerated().map { offset, weight in
            Part(index: max(0, min(count - 1, Int(first) - 1 + offset)), weight: weight)
        }
    }
}
