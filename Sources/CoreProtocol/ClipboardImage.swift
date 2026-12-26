import Foundation

public enum ClipboardImageType: UInt8, CaseIterable, Equatable, Sendable {
    case png = 1
    case jpeg = 2
    case heic = 3

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }
}

public extension ClipboardImageType {
    private static let pngStart = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    private static let jpegStart = Data([0xFF, 0xD8, 0xFF])
    private static let heicBrands: Set<String> = ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"]

    init?(startOf data: Data) {
        let start = Data(data.prefix(12))
        if start.starts(with: Self.pngStart) {
            self = .png
        } else if start.starts(with: Self.jpegStart) {
            self = .jpeg
        } else if start.count == 12, start[4 ..< 8] == Data("ftyp".utf8),
                  let brand = String(bytes: start[8 ..< 12], encoding: .ascii), Self.heicBrands.contains(brand) {
            self = .heic
        } else {
            return nil
        }
    }
}

public enum ClipboardImageLimits {
    public static let maxBytes: UInt64 = 16 * 1024 * 1024
    public static let maxPixels: UInt64 = 50_000_000
}

public struct ClipboardRevision: Equatable, Sendable {
    public let generation: UInt64
    public let revision: UInt64

    public init(generation: UInt64, revision: UInt64) throws(ProtocolError) {
        guard generation > 0, revision > 0 else {
            throw .valueOutOfRange("clipboard revision")
        }
        self.generation = generation
        self.revision = revision
    }
}

public struct ClipboardImageOffer: Equatable, Sendable {
    public let transferID: FileTransferID
    public let copy: ClipboardRevision?
    public let type: ClipboardImageType
    public let width: UInt32
    public let height: UInt32
    public let size: FileByteCount
    public let digest: FileSHA256Digest

    public init(
        transferID: FileTransferID,
        copy: ClipboardRevision?,
        type: ClipboardImageType,
        width: UInt32,
        height: UInt32,
        size: FileByteCount,
        digest: FileSHA256Digest
    ) throws(ProtocolError) {
        guard width > 0, height > 0,
              UInt64(width) * UInt64(height) <= ClipboardImageLimits.maxPixels
        else {
            throw .valueOutOfRange("clipboard image pixels")
        }
        guard size.value <= ClipboardImageLimits.maxBytes else {
            throw .valueOutOfRange("clipboard image bytes")
        }
        self.transferID = transferID
        self.copy = copy
        self.type = type
        self.width = width
        self.height = height
        self.size = size
        self.digest = digest
    }

    public func fileOffer() throws(ProtocolError) -> FileOffer {
        try FileOffer(
            transferID: transferID,
            name: TransferBasename("image.\(type.fileExtension)"),
            size: size,
            digest: digest
        )
    }
}

public enum ClipboardNotice: UInt8, CaseIterable, Equatable, Sendable {
    case textTooLarge = 1
    case imageTooLarge = 2
    case accessDenied = 3
}

public enum ClipboardMessage: Equatable, Sendable {
    case imageStatus(FileTransferStatus)
    case notice(ClipboardRevision, ClipboardNotice)

    public var isFromClient: Bool {
        switch self {
        case .imageStatus: true
        case .notice: false
        }
    }
}

private enum ClipboardMessageKind: UInt8 {
    case imageStatus = 1
    case notice = 2
}

extension ClipboardImageOffer {
    private static let push: UInt8 = 0
    private static let hostCopy: UInt8 = 1

    func encode(into writer: inout BinaryWriter) {
        writer.writeUUID(transferID.rawValue)
        writer.writeUInt8(copy == nil ? Self.push : Self.hostCopy)
        if let copy {
            writer.writeUInt64(copy.generation)
            writer.writeUInt64(copy.revision)
        }
        writer.writeUInt8(type.rawValue)
        writer.writeUInt32(width)
        writer.writeUInt32(height)
        writer.writeUInt64(size.value)
        writer.writeRawBytes(digest.bytes)
    }

    static func decode(_ reader: inout BinaryReader) throws(ProtocolError) -> Self {
        let transferID = try FileTransferID(reader.readUUID())
        let origin = try reader.readUInt8()
        let copy: ClipboardRevision?
        switch origin {
        case push: copy = nil
        case hostCopy: copy = try ClipboardRevision(generation: reader.readUInt64(), revision: reader.readUInt64())
        default: throw .valueOutOfRange("unknown clipboard image origin \(origin)")
        }
        let rawType = try reader.readUInt8()
        guard let type = ClipboardImageType(rawValue: rawType) else {
            throw .valueOutOfRange("unknown clipboard image type \(rawType)")
        }
        return try Self(
            transferID: transferID,
            copy: copy,
            type: type,
            width: reader.readUInt32(),
            height: reader.readUInt32(),
            size: FileByteCount(reader.readUInt64()),
            digest: FileSHA256Digest(reader.readRawBytes(count: FileSHA256Digest.byteCount))
        )
    }
}

extension ControlMessage {
    static func encodeClipboard(_ message: ClipboardMessage, into writer: inout BinaryWriter) throws(ProtocolError) {
        writer.writeUInt8(Tag.clipboard.rawValue)
        switch message {
        case let .imageStatus(status):
            writer.writeUInt8(ClipboardMessageKind.imageStatus.rawValue)
            try encodeFileTransferStatus(status, into: &writer)
        case let .notice(copy, notice):
            writer.writeUInt8(ClipboardMessageKind.notice.rawValue)
            writer.writeUInt64(copy.generation)
            writer.writeUInt64(copy.revision)
            writer.writeUInt8(notice.rawValue)
        }
    }

    static func decodeClipboard(_ reader: inout BinaryReader) throws(ProtocolError) -> ClipboardMessage {
        let rawKind = try reader.readUInt8()
        guard let kind = ClipboardMessageKind(rawValue: rawKind) else {
            throw .valueOutOfRange("unknown clipboard message \(rawKind)")
        }
        switch kind {
        case .imageStatus:
            return try .imageStatus(decodeFileTransferStatus(&reader))
        case .notice:
            let copy = try ClipboardRevision(generation: reader.readUInt64(), revision: reader.readUInt64())
            let rawNotice = try reader.readUInt8()
            guard let notice = ClipboardNotice(rawValue: rawNotice) else {
                throw .valueOutOfRange("unknown clipboard notice \(rawNotice)")
            }
            return .notice(copy, notice)
        }
    }
}
