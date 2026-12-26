import CoreProtocol
import Foundation
import ImageIO

enum ClipboardPictureError: Error, Equatable, Sendable {
    case notAnImage
    case tooLarge
}

typealias ClipboardPictureResult = Result<ClipboardPicture, ClipboardPictureError>
typealias ClipboardPictureConversion = @Sendable (Data, ClipboardImageType?) async -> ClipboardPictureResult

struct ClipboardPicture: Equatable, Sendable {
    static let convert: ClipboardPictureConversion = { data, expected in
        await Task.detached(priority: .utility) {
            Result { () throws(ClipboardPictureError) in try ClipboardPicture(data: data, expected: expected) }
        }.value
    }

    private static let tiffStarts: Set<Data> = [Data([0x49, 0x49, 0x2A, 0]), Data([0x4D, 0x4D, 0, 0x2A])]

    let type: ClipboardImageType
    let data: Data
    let width: UInt32
    let height: UInt32

    init(type: ClipboardImageType, data: Data, width: UInt32, height: UInt32) {
        self.type = type
        self.data = data
        self.width = width
        self.height = height
    }

    init(data: Data, expected: ClipboardImageType?) throws(ClipboardPictureError) {
        let present = ClipboardImageType(startOf: data)
        guard present == expected, present != nil || Self.tiffStarts.contains(Data(data.prefix(4))),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == present?.identifier ?? ClipboardTypes.tiff,
              let size = Self.pixelSize(of: source)
        else {
            throw .notAnImage
        }
        guard UInt64(size.width) * UInt64(size.height) <= ClipboardImageLimits.maxPixels else {
            throw .tooLarge
        }
        guard let bytes = present == nil ? Self.encoded(source, as: .png) : data else {
            throw .notAnImage
        }
        guard bytes.count <= ClipboardImageLimits.maxBytes else {
            throw .tooLarge
        }
        self.init(type: present ?? .png, data: bytes, width: size.width, height: size.height)
    }

    func representations() -> [ClipboardRepresentation]? {
        let original = ClipboardRepresentation(type: type.identifier, data: data)
        guard type != .png else {
            return [original]
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let png = Self.isUpright(source)
              ? Self.encoded(source, as: .png)
              : Self.uprightPNG(source, side: max(width, height))
        else {
            return nil
        }
        return [ClipboardRepresentation(type: ClipboardImageType.png.identifier, data: png), original]
    }

    private static func isUpright(_ source: CGImageSource) -> Bool {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1 == 1
    }

    private static func uprightPNG(_ source: CGImageSource, side: UInt32) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side
        ]
        let data = NSMutableData()
        let type = ClipboardImageType.png.identifier as CFString
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(data, type, 1, nil)
        else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func pixelSize(of source: CGImageSource) -> (width: UInt32, height: UInt32)? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? UInt32,
              let height = properties[kCGImagePropertyPixelHeight] as? UInt32,
              width > 0, height > 0
        else {
            return nil
        }
        return (width, height)
    }

    private static func encoded(_ source: CGImageSource, as type: ClipboardImageType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
