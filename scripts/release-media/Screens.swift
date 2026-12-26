import CoreGraphics
import Foundation
import ImageIO

struct MediaError: Error, CustomStringConvertible {
    let description: String
}

enum Device: String {
    case phone
    case pad
    case duo

    var folder: String {
        switch self {
        case .phone: "client"
        case .pad: "client/ipad"
        case .duo: "client/duo"
        }
    }
}

enum Look: String, CaseIterable {
    case light
    case dark
}

struct Still {
    let image: CGImage
    let places: [String: CGRect]

    var aspect: CGFloat {
        CGFloat(image.width) / CGFloat(image.height)
    }

    func place(_ name: String) throws -> CGRect {
        guard let place = places[name] else {
            throw MediaError(description: "a sample screen has no element with the name \(name)")
        }
        return place
    }

    func part(_ name: String) throws -> CGImage {
        let place = try place(name)
        let (width, height) = (CGFloat(image.width), CGFloat(image.height))
        let area = CGRect(
            x: place.minX * width,
            y: place.minY * height,
            width: place.width * width,
            height: place.height * height
        )
        guard let part = image.cropping(to: area.integral) else {
            throw MediaError(description: "\(name) lies outside its sample screen")
        }
        return part
    }
}

struct SessionStill {
    let overlay: Still
    let picture: CGRect

    var trackpad: CGRect {
        CGRect(x: 0, y: picture.maxY, width: 1, height: 1 - picture.maxY)
    }
}

struct ScreenShelf {
    let root: URL

    func still(_ name: String, _ device: Device, _ look: Look) throws -> Still {
        let base = root.appending(path: device.folder).appending(path: "\(name)-\(look.rawValue)")
        let image = try readImage(base.appendingPathExtension("png"))
        guard (image.width > image.height) == (device == .pad) else {
            throw MediaError(description: "\(base.path()).png is turned the wrong way")
        }
        let data = try Data(contentsOf: base.appendingPathExtension("json"))
        let places = try JSONDecoder().decode([String: [CGFloat]].self, from: data)
        return Still(image: image, places: places.compactMapValues { sides in
            sides.count == 4 ? CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]) : nil
        })
    }

    func session(_ name: String, _ device: Device, _ look: Look) throws -> SessionStill {
        let onBlack = try still("\(name)@black", device, look)
        let onWhite = try still("\(name)@white", device, look)
        let black = try Bitmap(onBlack.image)
        let white = try Bitmap(onWhite.image)
        guard black.width == white.width, black.height == white.height else {
            throw MediaError(description: "\(name) has two sizes")
        }
        var overlay = black
        var bounds = CGRect.null
        for row in 0 ..< black.height {
            for column in 0 ..< black.width {
                let at = row * black.width * 4 + column * 4
                let through = (0 ..< 3).map { Int(white.bytes[at + $0]) - Int(black.bytes[at + $0]) }.reduce(0, +) / 3
                overlay.bytes[at + 3] = UInt8(255 - max(0, min(255, through)))
                if through > 200 {
                    bounds = bounds.union(CGRect(x: column, y: row, width: 1, height: 1))
                }
            }
        }
        guard !bounds.isNull else {
            throw MediaError(description: "\(name) shows no Mac picture")
        }
        let size = CGSize(width: black.width, height: black.height)
        return try SessionStill(
            overlay: Still(image: overlay.image(), places: onBlack.places),
            picture: CGRect(
                x: bounds.minX / size.width,
                y: bounds.minY / size.height,
                width: bounds.width / size.width,
                height: bounds.height / size.height
            )
        )
    }

    private func readImage(_ file: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw MediaError(description: "no picture at \(file.path())")
        }
        return image
    }
}

struct Bitmap {
    let width: Int
    let height: Int
    var bytes: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = bytes.withUnsafeMutableBytes { Self.context(on: $0.baseAddress, width: width, height: height) }
        guard let context else {
            throw MediaError(description: "no memory for a picture")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func image() throws -> CGImage {
        var copy = bytes
        let made = copy.withUnsafeMutableBytes { raw in
            Self.context(on: raw.baseAddress, width: width, height: height)?.makeImage()
        }
        guard let made else {
            throw MediaError(description: "no memory for a picture")
        }
        return made
    }

    static func context(on memory: UnsafeMutableRawPointer?, width: Int, height: Int) -> CGContext? {
        CGContext(
            data: memory,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: .picture,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
