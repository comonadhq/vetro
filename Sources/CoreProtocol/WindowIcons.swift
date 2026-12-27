import Foundation

public struct WindowIconRequest: Equatable, Sendable {
    public static let limit = 24
    public let windows: [WindowIdentity]

    public init(_ windows: [WindowIdentity]) throws(ProtocolError) {
        guard let first = windows.first, windows.count <= Self.limit,
              windows.allSatisfy({ $0.catalogRevision == first.catalogRevision }),
              Set(windows.map(\.ownerPID)).count == windows.count else {
            throw .valueOutOfRange("invalid window icon request")
        }
        self.windows = windows
    }
}

public struct WindowIcon: Equatable, Sendable {
    public static let side = 96
    public static let maxBytes = 32 * 1024
    public let window: WindowIdentity
    public let png: Data

    public init(window: WindowIdentity, png: Data) throws(ProtocolError) {
        guard png.count <= Self.maxBytes, ClipboardImageType(startOf: png) == .png else {
            throw .valueOutOfRange("invalid window icon")
        }
        self.window = window
        self.png = png
    }
}

extension ControlMessage {
    static func decodeIconRequest(_ reader: inout BinaryReader) throws(ProtocolError) -> WindowIconRequest {
        let count = try Int(reader.readUInt8())
        guard count <= WindowIconRequest.limit else { throw .valueOutOfRange("too many window icons") }
        var windows: [WindowIdentity] = []
        for _ in 0 ..< count {
            try windows.append(decodeWindowIdentity(&reader))
        }
        return try WindowIconRequest(windows)
    }
}
