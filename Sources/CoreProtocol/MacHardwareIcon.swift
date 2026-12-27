import Foundation

public struct MacHardwareIcon: Equatable, Sendable {
    public static let side = 192
    public static let maxBytes = 48 * 1024
    public let png: Data

    public init(png: Data) throws(ProtocolError) {
        guard png.count <= Self.maxBytes, ClipboardImageType(startOf: png) == .png else {
            throw .valueOutOfRange("invalid Mac icon")
        }
        self.png = png
    }
}
