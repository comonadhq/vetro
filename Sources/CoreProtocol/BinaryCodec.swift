import Foundation

public struct BinaryWriter: Sendable {
    public private(set) var data = Data()

    public init(capacity: Int = 64) {
        data.reserveCapacity(capacity)
    }

    public mutating func writeUInt8(_ value: UInt8) {
        data.append(value)
    }

    public mutating func writeBool(_ value: Bool) {
        data.append(value ? 1 : 0)
    }

    public mutating func writeUInt16(_ value: UInt16) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    public mutating func writeUInt32(_ value: UInt32) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    public mutating func writeInt32(_ value: Int32) {
        writeUInt32(UInt32(bitPattern: value))
    }

    public mutating func writeUInt64(_ value: UInt64) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    public mutating func writeFloat(_ value: Float) {
        writeUInt32(value.bitPattern)
    }

    public mutating func writeDouble(_ value: Double) throws(ProtocolError) {
        guard value.isFinite else {
            throw .valueOutOfRange("non-finite double")
        }
        writeUInt64(value.bitPattern)
    }

    public mutating func writeUUID(_ value: UUID) {
        withUnsafeBytes(of: value.uuid) { data.append(contentsOf: $0) }
    }

    public mutating func writeRawBytes(_ bytes: Data) {
        data.append(bytes)
    }

    public mutating func writeLengthPrefixedBytes(_ bytes: Data, maxBytes: Int) throws(ProtocolError) {
        guard bytes.count <= maxBytes else {
            throw .valueOutOfRange("byte payload exceeds \(maxBytes) bytes")
        }
        writeUInt32(UInt32(bytes.count))
        data.append(bytes)
    }

    public mutating func writeString(_ value: String, maxBytes: Int) throws(ProtocolError) {
        let utf8 = Data(value.utf8)
        guard utf8.count <= maxBytes else {
            throw .valueOutOfRange("string exceeds \(maxBytes) UTF-8 bytes")
        }
        writeUInt16(UInt16(utf8.count))
        data.append(utf8)
    }
}

public struct BinaryReader: Sendable {
    private let bytes: [UInt8]
    private var cursor = 0

    public init(_ data: Data) {
        bytes = Array(data)
    }

    public var remainingCount: Int {
        bytes.count - cursor
    }

    public mutating func readUInt8() throws(ProtocolError) -> UInt8 {
        guard cursor < bytes.count else {
            throw .truncatedFrame
        }
        let value = bytes[cursor]
        cursor += 1
        return value
    }

    public mutating func readBool() throws(ProtocolError) -> Bool {
        let raw = try readUInt8()
        switch raw {
        case 0:
            return false
        case 1:
            return true
        default:
            throw .valueOutOfRange("boolean must be 0 or 1")
        }
    }

    public mutating func readUInt16() throws(ProtocolError) -> UInt16 {
        guard remainingCount >= 2 else {
            throw .truncatedFrame
        }
        let value = (UInt16(bytes[cursor]) << 8) | UInt16(bytes[cursor + 1])
        cursor += 2
        return value
    }

    public mutating func readUInt32() throws(ProtocolError) -> UInt32 {
        guard remainingCount >= 4 else {
            throw .truncatedFrame
        }
        let value = (UInt32(bytes[cursor]) << 24)
            | (UInt32(bytes[cursor + 1]) << 16)
            | (UInt32(bytes[cursor + 2]) << 8)
            | UInt32(bytes[cursor + 3])
        cursor += 4
        return value
    }

    public mutating func readInt32() throws(ProtocolError) -> Int32 {
        try Int32(bitPattern: readUInt32())
    }

    public mutating func readUInt64() throws(ProtocolError) -> UInt64 {
        guard remainingCount >= 8 else {
            throw .truncatedFrame
        }
        var value: UInt64 = 0
        for offset in 0 ..< 8 {
            value = (value << 8) | UInt64(bytes[cursor + offset])
        }
        cursor += 8
        return value
    }

    public mutating func readFloat() throws(ProtocolError) -> Float {
        let bits = try readUInt32()
        let value = Float(bitPattern: bits)
        guard value.isFinite else {
            throw .valueOutOfRange("non-finite float")
        }
        return value
    }

    public mutating func readDouble() throws(ProtocolError) -> Double {
        let bits = try readUInt64()
        let value = Double(bitPattern: bits)
        guard value.isFinite else {
            throw .valueOutOfRange("non-finite double")
        }
        return value
    }

    public mutating func readUUID() throws(ProtocolError) -> UUID {
        guard remainingCount >= 16 else {
            throw .truncatedFrame
        }
        let raw = (
            bytes[cursor], bytes[cursor + 1], bytes[cursor + 2], bytes[cursor + 3],
            bytes[cursor + 4], bytes[cursor + 5], bytes[cursor + 6], bytes[cursor + 7],
            bytes[cursor + 8], bytes[cursor + 9], bytes[cursor + 10], bytes[cursor + 11],
            bytes[cursor + 12], bytes[cursor + 13], bytes[cursor + 14], bytes[cursor + 15]
        )
        cursor += 16
        return UUID(uuid: raw)
    }

    public mutating func readRawBytes(count: Int) throws(ProtocolError) -> Data {
        guard count >= 0 else {
            throw .valueOutOfRange("negative byte count")
        }
        guard remainingCount >= count else {
            throw .truncatedFrame
        }
        let slice = Data(bytes[cursor ..< (cursor + count)])
        cursor += count
        return slice
    }

    public mutating func readLengthPrefixedBytes(maxBytes: Int) throws(ProtocolError) -> Data {
        let length = try Int(readUInt32())
        guard length <= maxBytes else {
            throw .valueOutOfRange("byte payload exceeds \(maxBytes) bytes")
        }
        guard remainingCount >= length else {
            throw .truncatedFrame
        }
        let slice = Data(bytes[cursor ..< (cursor + length)])
        cursor += length
        return slice
    }

    public mutating func readString(maxBytes: Int) throws(ProtocolError) -> String {
        let length = try Int(readUInt16())
        guard length <= maxBytes else {
            throw .valueOutOfRange("string exceeds \(maxBytes) UTF-8 bytes")
        }
        guard remainingCount >= length else {
            throw .truncatedFrame
        }
        let slice = bytes[cursor ..< (cursor + length)]
        cursor += length
        guard let text = String(bytes: slice, encoding: .utf8) else {
            throw .invalidUTF8
        }
        return text
    }

    public func ensureEmpty() throws(ProtocolError) {
        guard remainingCount == 0 else {
            throw .trailingBytes(remainingCount)
        }
    }
}
