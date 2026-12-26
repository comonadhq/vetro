import Foundation

public struct FileByteCount: Equatable, Comparable, Sendable {
    public static let maximum: UInt64 = 2 * 1024 * 1024 * 1024
    public static let maximumWithoutLargeFiles: UInt64 = 100 * 1024 * 1024

    public let value: UInt64

    public init(_ value: UInt64) throws(ProtocolError) {
        guard value > 0, value <= Self.maximum else {
            throw .valueOutOfRange("file size must be 1 byte to 2 GB")
        }
        self.value = value
    }

    public static func maximum(for features: ProtocolFeatureSet) -> UInt64 {
        features.contains(.largeFiles) ? maximum : maximumWithoutLargeFiles
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.value < rhs.value
    }
}

public struct FileSHA256Digest: Equatable, Sendable {
    public static let byteCount = 32

    public let bytes: Data

    public init(_ bytes: Data) throws(ProtocolError) {
        guard bytes.count == Self.byteCount else {
            throw .valueOutOfRange("SHA-256 digest must be 32 bytes")
        }
        self.bytes = bytes
    }
}

public struct TransferBasename: Equatable, Sendable {
    public static let maxBytes = 200

    public let value: String

    public init(_ raw: String) throws(ProtocolError) {
        let clean = raw.precomposedStringWithCanonicalMapping
        let hasControl = clean.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        guard !clean.isEmpty,
              clean != ".",
              clean != "..",
              !clean.hasPrefix("."),
              clean.utf8.count <= Self.maxBytes,
              !clean.contains("/"),
              !clean.contains(":"),
              !clean.contains("\\"),
              !hasControl
        else {
            throw .valueOutOfRange("file basename")
        }
        value = clean
    }

    public func candidate(attempt: UInt16) -> String {
        guard attempt > 0 else {
            return value
        }
        guard let dot = value.lastIndex(of: "."), dot != value.startIndex else {
            return "\(value) (\(attempt))"
        }
        return "\(value[..<dot]) (\(attempt))\(value[dot...])"
    }
}

public struct FileTransferID: Equatable, Hashable, Sendable {
    public let rawValue: UUID

    public init(_ rawValue: UUID) {
        self.rawValue = rawValue
    }
}

public struct FileOffer: Equatable, Sendable {
    public let transferID: FileTransferID
    public let name: TransferBasename
    public let size: FileByteCount
    public let digest: FileSHA256Digest

    public init(transferID: FileTransferID, name: TransferBasename, size: FileByteCount, digest: FileSHA256Digest) {
        self.transferID = transferID
        self.name = name
        self.size = size
        self.digest = digest
    }
}

public struct FileChunk: Equatable, Sendable {
    public static let maxBytes = 16 * 1024

    public let transferID: FileTransferID
    public let offset: UInt64
    public let bytes: Data

    public init(transferID: FileTransferID, offset: UInt64, bytes: Data) throws(ProtocolError) {
        guard !bytes.isEmpty,
              bytes.count <= Self.maxBytes,
              offset < FileByteCount.maximum,
              UInt64(bytes.count) <= FileByteCount.maximum - offset
        else {
            throw .valueOutOfRange("file chunk")
        }
        self.transferID = transferID
        self.offset = offset
        self.bytes = bytes
    }

    public var endOffset: UInt64 {
        offset + UInt64(bytes.count)
    }
}

public enum FileTransferFailure: UInt8, CaseIterable, Equatable, Sendable {
    case cancelledByClient = 1
    case viewOnly = 2
    case tooLarge = 3
    case integrity = 4
    case storage = 5
    case protocolViolation = 6
    case disconnected = 7
    case busy = 8
    case creditTimeout = 9
    case screenLocked = 10
}

public enum BulkFrame: Equatable, Sendable {
    private enum Tag: UInt8 {
        case offer = 1
        case chunk = 2
        case complete = 3
        case cancel = 4
        case imageOffer = 5
    }

    case offer(FileOffer)
    case chunk(FileChunk)
    case complete(FileTransferID)
    case cancel(FileTransferID, FileTransferFailure)
    case imageOffer(ClipboardImageOffer)

    public var transferID: FileTransferID {
        switch self {
        case let .offer(offer): offer.transferID
        case let .chunk(chunk): chunk.transferID
        case let .complete(id), let .cancel(id, _): id
        case let .imageOffer(offer): offer.transferID
        }
    }

    public func encode() throws(ProtocolError) -> Data {
        var writer = BinaryWriter(capacity: 64)
        switch self {
        case let .offer(offer):
            writer.writeUInt8(Tag.offer.rawValue)
            writer.writeUUID(offer.transferID.rawValue)
            try writer.writeString(offer.name.value, maxBytes: TransferBasename.maxBytes)
            writer.writeUInt64(offer.size.value)
            writer.writeRawBytes(offer.digest.bytes)
        case let .chunk(chunk):
            writer.writeUInt8(Tag.chunk.rawValue)
            writer.writeUUID(chunk.transferID.rawValue)
            writer.writeUInt64(chunk.offset)
            try writer.writeLengthPrefixedBytes(chunk.bytes, maxBytes: FileChunk.maxBytes)
        case let .complete(transferID):
            writer.writeUInt8(Tag.complete.rawValue)
            writer.writeUUID(transferID.rawValue)
        case let .cancel(transferID, failure):
            writer.writeUInt8(Tag.cancel.rawValue)
            writer.writeUUID(transferID.rawValue)
            writer.writeUInt8(failure.rawValue)
        case let .imageOffer(offer):
            writer.writeUInt8(Tag.imageOffer.rawValue)
            offer.encode(into: &writer)
        }
        return writer.data
    }

    public static func decode(_ data: Data) throws(ProtocolError) -> Self {
        var reader = BinaryReader(data)
        let rawTag = try reader.readUInt8()
        guard let tag = Tag(rawValue: rawTag) else {
            throw .unknownMessageTag(rawTag)
        }
        let frame: Self
        switch tag {
        case .offer:
            let transferID = try FileTransferID(reader.readUUID())
            let name = try TransferBasename(reader.readString(maxBytes: TransferBasename.maxBytes))
            let size = try FileByteCount(reader.readUInt64())
            let digest = try FileSHA256Digest(reader.readRawBytes(count: FileSHA256Digest.byteCount))
            frame = .offer(FileOffer(transferID: transferID, name: name, size: size, digest: digest))
        case .chunk:
            let transferID = try FileTransferID(reader.readUUID())
            let offset = try reader.readUInt64()
            let bytes = try reader.readLengthPrefixedBytes(maxBytes: FileChunk.maxBytes)
            frame = try .chunk(FileChunk(transferID: transferID, offset: offset, bytes: bytes))
        case .complete:
            frame = try .complete(FileTransferID(reader.readUUID()))
        case .cancel:
            let transferID = try FileTransferID(reader.readUUID())
            let rawFailure = try reader.readUInt8()
            guard let failure = FileTransferFailure(rawValue: rawFailure) else {
                throw .valueOutOfRange("unknown file transfer failure \(rawFailure)")
            }
            frame = .cancel(transferID, failure)
        case .imageOffer:
            frame = try .imageOffer(ClipboardImageOffer.decode(&reader))
        }
        try reader.ensureEmpty()
        return frame
    }
}

public enum FileTransferStatus: Equatable, Sendable {
    public static let maxSavedNameBytes = 256

    case credit(FileTransferID, creditLimit: UInt64)
    case saved(FileTransferID, savedName: String)
    case failed(FileTransferID, FileTransferFailure)
    case needsSpace(FileTransferID, missingBytes: UInt64)
}
