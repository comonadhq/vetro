import CoreGraphics
import Foundation

struct DesktopColors: Equatable, Sendable {
    enum Shape: String { case circle, square, rectangle, bar }

    struct Mark: Equatable, Identifiable, Sendable {
        let id: Int
        let shape: Shape
        let color: String
        let red: Int
        let green: Int
        let blue: Int
        let frame: CGRect
        let place: String
        var name: String { color.capitalized + " " + shape.rawValue }
        var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    }

    let marks: [Mark]
    let cropped: Bool

    struct Query {
        let color: String?
        let shape: Shape?
        let count: Bool
        let explicit: Bool

        init?(_ text: String) {
            let prefix = #/
                ^(?:(?:what|which)\x20colou?rs?\x20(?:is|are)|how\x20many|where\x20(?:is|are)|
                show(?:\x20me)?|highlight|locate|find|point\x20to|look\x20for)\x20+
            /#
            let original = (DesktopVision.subject(text) ?? text).lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            explicit = original.prefixMatch(of: prefix) != nil
            let subject = original.replacing(prefix, with: "")
                .replacing(/^(?:a|an|the)[ ]+/, with: "")
                .replacing(/(?: are there| on screen| in this window)?[.?!]*$/, with: "")
            if original.isEmpty || ["colors", "colours", "colors and shapes", "colours and shapes"].contains(subject) {
                color = nil
                shape = nil
                count = false
                return
            }
            let pigment = /^(red|orange|yellow|green|teal|cyan|blue|purple|pink)(?: +|$)/
            let object = subject.replacing(pigment, with: "")
            color = subject.prefixMatch(of: pigment).map { String($0.1) }
            if object.isEmpty, color != nil {
                shape = nil
            } else {
                guard let match = object.wholeMatch(of: /(?:status +)?(circle|dot|square|rectangle|bar)s?/) else {
                    return nil
                }
                shape = match.1 == "dot" ? .circle : Shape(rawValue: String(match.1))
            }
            count = original.hasPrefix("how many")
        }

        func matches(_ mark: Mark) -> Bool {
            (color == nil || mark.color == color) &&
                (shape == nil || mark.shape == shape || (shape == .rectangle && mark.shape == .bar))
        }
    }

    func results(for text: String) -> [Mark] {
        guard let query = Query(text) else { return [] }
        return marks.filter(query.matches)
    }

    func answer(_ text: String) -> DesktopReading.Answer {
        guard let query = Query(text) else {
            return DesktopReading.Answer(title: "Try a color or shape, such as “blue circle”.", rows: [])
        }
        let found = marks.filter(query.matches)
        let title: String = if found.isEmpty {
            cropped ? "Partial scan. Check the window." : "No matching solid shapes found."
        } else if found.count == 1, let mark = found.first, !query.count, !cropped {
            mark.name
        } else {
            "\(cropped ? "At least " : "")\(found.count) possible \(found.count == 1 ? "match" : "matches")"
        }
        let rows = found.map { mark in
            DesktopReading.Row(id: mark.id, cells: [.init(text: mark.name + ", " + mark.place, frame: mark.frame)])
        }
        return DesktopReading.Answer(title: title, rows: rows)
    }

    @concurrent
    static func scan(
        _ image: CGImage, frame: CGRect, while allowed: @Sendable () -> Bool
    ) async -> Self? {
        guard !frame.isEmpty, !frame.isInfinite, !Task.isCancelled, allowed(),
              let bitmap = Bitmap(image) else { return nil }
        var colors = bitmap.hues()
        var matches: [Mark] = []
        var pending: [Int] = []
        for index in colors.indices {
            if index.isMultiple(of: 4096), Task.isCancelled || !allowed() { return nil }
            guard let color = colors[index] else { continue }
            bitmap.collect(index, color: color, labels: &colors, into: &pending)
            guard let shape = bitmap.geometry(pending) else { continue }
            if matches.count == 80 {
                return !Task.isCancelled && allowed() ? Self(marks: matches, cropped: true) : nil
            }
            let box = CGRect(
                x: frame.minX + frame.width * shape.unit.minX,
                y: frame.minY + frame.height * shape.unit.minY,
                width: frame.width * shape.unit.width,
                height: frame.height * shape.unit.height
            )
            let x = shape.unit.midX
            let y = shape.unit.midY
            let column = x < 0.33 ? "left" : x > 0.67 ? "right" : "center"
            let row = y < 0.33 ? "top" : y > 0.67 ? "bottom" : "middle"
            let rgb = bitmap.average(pending)
            matches.append(Mark(
                id: index,
                shape: shape.kind,
                color: color,
                red: rgb.red,
                green: rgb.green,
                blue: rgb.blue,
                frame: box,
                place: "\(row) \(column)"
            ))
        }
        return !Task.isCancelled && allowed() ? Self(marks: matches, cropped: false) : nil
    }
}

private extension DesktopColors {
    struct RGB {
        let red: Int
        let green: Int
        let blue: Int
    }

    struct Bitmap {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        init?(_ image: CGImage) {
            let factor = min(1, 720 / Double(max(image.width, image.height)))
            let w = Int(Double(image.width) * factor)
            let h = Int(Double(image.height) * factor)
            guard w >= 8, h >= 8, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var bytes = [UInt8](repeating: 0, count: 4 * w * h)
            let rendered = bytes.withUnsafeMutableBytes { buffer in
                let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                guard let context = CGContext(
                    data: buffer.baseAddress,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: space,
                    bitmapInfo: flags
                ) else { return false }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard rendered else { return nil }
            width = w
            height = h
            pixels = bytes
        }

        func hues() -> [String?] {
            stride(from: 0, to: pixels.count, by: 4).map { index in
                guard pixels[index + 3] >= 230 else { return nil }
                let r = Int(pixels[index])
                let g = Int(pixels[index + 1])
                let b = Int(pixels[index + 2])
                let peak = max(r, g, b)
                let span = peak - min(r, g, b)
                guard peak > 65, span > 40, span * 4 >= peak else { return nil }
                let angle: Int = if r == peak {
                    (360 + 60 * (g - b) / span) % 360
                } else if g == peak {
                    120 + 60 * (b - r) / span
                } else {
                    240 + 60 * (r - g) / span
                }
                return Self.color(at: angle)
            }
        }

        static func color(at angle: Int) -> String {
            switch angle {
            case 14 ..< 44: "orange"
            case 44 ..< 72: "yellow"
            case 72 ..< 160: "green"
            case 160 ..< 177: "teal"
            case 177 ..< 200: "cyan"
            case 200 ..< 252: "blue"
            case 252 ..< 300: "purple"
            case 300 ..< 344: "pink"
            default: "red"
            }
        }

        func collect(_ origin: Int, color: String, labels: inout [String?], into queue: inout [Int]) {
            queue.removeAll(keepingCapacity: true)
            func add(_ index: Int) {
                guard labels[index] == color else { return }
                labels[index] = nil
                queue.append(index)
            }
            add(origin)
            var cursor = 0
            while cursor < queue.count {
                let index = queue[cursor]
                if index >= width { add(index - width) }
                if index + width < labels.count { add(index + width) }
                if index % width > 0 { add(index - 1) }
                if index % width < width - 1 { add(index + 1) }
                cursor += 1
            }
        }

        func average(_ area: [Int]) -> RGB {
            func mean(_ channel: Int) -> Int {
                area.reduce(0) { $0 + Int(pixels[$1 * 4 + channel]) } / area.count
            }
            return RGB(red: mean(0), green: mean(1), blue: mean(2))
        }

        func geometry(_ area: [Int]) -> (unit: CGRect, kind: Shape)? {
            guard area.count >= 48, area.count < width * height / 2 else { return nil }
            var left = width
            var right = 0
            var top = height
            var bottom = 0
            for index in area {
                left = min(left, index % width)
                right = max(right, index % width)
                top = min(top, index / width)
                bottom = max(bottom, index / width)
            }
            let w = right - left + 1
            let h = bottom - top + 1
            guard min(w, h) >= 8, left > 0, top > 0, right < width - 1, bottom < height - 1 else { return nil }
            let fill = Double(area.count) / Double(w * h)
            let ratio = Double(max(w, h)) / Double(min(w, h))
            let shape: Shape
            if fill >= 0.93 {
                shape = ratio < 1.08 ? .square : ratio >= 2 ? .bar : .rectangle
            } else {
                guard ratio < 1.12, (0.70 ... 0.86).contains(fill) else { return nil }
                let inside = area.count { index in
                    let x = (2 * Double(index % width - left) + 1) / Double(w) - 1
                    let y = (2 * Double(index / width - top) + 1) / Double(h) - 1
                    return x * x + y * y <= 1.06
                }
                guard inside * 100 >= area.count * 97 else { return nil }
                shape = .circle
            }
            return (CGRect(
                x: Double(left) / Double(width),
                y: Double(top) / Double(height),
                width: Double(w) / Double(width),
                height: Double(h) / Double(height)
            ), shape)
        }
    }
}
