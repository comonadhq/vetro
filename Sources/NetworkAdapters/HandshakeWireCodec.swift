import CryptoNoise
import Foundation

public enum HandshakeWireMode: UInt8, Equatable, Sendable {
    case pairing = 0x01
    case reconnect = 0x02
    case probe = 0x03
}

public enum HandshakeClientMessage: Equatable, Sendable {
    case pairing(ticketID: Data, noiseMessage1: Data)
    case reconnect(noiseMessage1: Data)
    case probe(noiseMessage1: Data)

    public func encode() throws(NetworkAdapterError) -> Data {
        switch self {
        case let .pairing(ticketID, message1):
            guard ticketID.count == PairingTicket.ticketIDByteCount else {
                throw .invalidHandshakeHeader
            }
            guard message1.count <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: message1.count)
            }
            var data = Data(capacity: 1 + ticketID.count + 2 + message1.count)
            data.append(HandshakeWireMode.pairing.rawValue)
            data.append(ticketID)
            data.append(contentsOf: bigEndianUInt16(UInt16(message1.count)))
            data.append(message1)
            return data
        case let .reconnect(message1):
            return try encodeModeWithMessage(.reconnect, message1: message1)
        case let .probe(message1):
            return try encodeModeWithMessage(.probe, message1: message1)
        }
    }

    private func encodeModeWithMessage(
        _ mode: HandshakeWireMode,
        message1: Data
    ) throws(NetworkAdapterError) -> Data {
        guard message1.count <= HandshakeState.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: message1.count)
        }
        var data = Data(capacity: 1 + 2 + message1.count)
        data.append(mode.rawValue)
        data.append(contentsOf: bigEndianUInt16(UInt16(message1.count)))
        data.append(message1)
        return data
    }
}

public enum HandshakeServerResponse: Equatable, Sendable {
    case accepted(noiseMessage2: Data)
    case rejected(HandshakeRejectionCode)

    private static let acceptedStatusByte: UInt8 = 0x00

    public func encode() throws(NetworkAdapterError) -> Data {
        switch self {
        case let .accepted(message2):
            guard message2.count <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: message2.count)
            }
            var data = Data(capacity: 3 + message2.count)
            data.append(Self.acceptedStatusByte)
            data.append(contentsOf: bigEndianUInt16(UInt16(message2.count)))
            data.append(message2)
            return data
        case let .rejected(code):
            return Data([code.rawValue])
        }
    }

    public static func read(from channel: QuicStreamChannel) async throws(NetworkAdapterError) -> Self {
        let statusData = try await channel.readExact(count: 1)
        guard let statusByte = statusData.first else {
            throw .connectionClosed
        }
        if statusByte == acceptedStatusByte {
            let lengthBytes = try await channel.readExact(count: 2)
            let length = decodeBigEndianUInt16(lengthBytes)
            guard length <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: length)
            }
            let message2 = try await channel.readExact(count: length)
            return .accepted(noiseMessage2: message2)
        }
        guard let code = HandshakeRejectionCode(rawValue: statusByte) else {
            throw .invalidHandshakeHeader
        }
        return .rejected(code)
    }
}

public enum HandshakeConfirmation {
    public static let clientTag = Data("vetro-confirm-v1".utf8)
    public static let serverReadyTag = Data("vetro-ready-v1".utf8)
}

public enum HandshakeFinalResponse: Equatable, Sendable {
    case ready(encryptedAck: Data)
    case rejected(HandshakeRejectionCode)

    private static let readyStatusByte: UInt8 = 0x00

    public func encode() throws(NetworkAdapterError) -> Data {
        switch self {
        case let .ready(encryptedAck):
            guard encryptedAck.count <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: encryptedAck.count)
            }
            var data = Data(capacity: 3 + encryptedAck.count)
            data.append(Self.readyStatusByte)
            data.append(contentsOf: bigEndianUInt16(UInt16(encryptedAck.count)))
            data.append(encryptedAck)
            return data
        case let .rejected(code):
            return Data([code.rawValue])
        }
    }

    public static func read(from channel: QuicStreamChannel) async throws(NetworkAdapterError) -> Self {
        let statusData = try await channel.readExact(count: 1)
        guard let statusByte = statusData.first else {
            throw .connectionClosed
        }
        if statusByte == readyStatusByte {
            let lengthBytes = try await channel.readExact(count: 2)
            let length = decodeBigEndianUInt16(lengthBytes)
            guard length <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: length)
            }
            let encryptedAck = try await channel.readExact(count: length)
            return .ready(encryptedAck: encryptedAck)
        }
        guard let code = HandshakeRejectionCode(rawValue: statusByte) else {
            throw .invalidHandshakeHeader
        }
        return .rejected(code)
    }
}

func verifyClientHandshakeConfirmation(
    on channel: QuicStreamChannel,
    transport: inout TransportSession
) async throws(NetworkAdapterError) {
    let ciphertext = try await channel.readLengthPrefixedCiphertext()
    let plaintext: Data
    do {
        plaintext = try transport.decrypt(ciphertext)
    } catch {
        throw .noise(error)
    }
    guard plaintext == HandshakeConfirmation.clientTag else {
        throw .noise(.authenticationFailed)
    }
}

func encodeServerHandshakeReady(
    transport: inout TransportSession
) throws(NetworkAdapterError) -> Data {
    let encryptedAck: Data
    do {
        encryptedAck = try transport.encrypt(HandshakeConfirmation.serverReadyTag)
    } catch {
        throw .noise(error)
    }
    return try HandshakeFinalResponse.ready(encryptedAck: encryptedAck).encode()
}

func bigEndianUInt16(_ value: UInt16) -> [UInt8] {
    [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
}

func bigEndianUInt32(_ value: UInt32) -> [UInt8] {
    [
        UInt8((value >> 24) & 0xFF),
        UInt8((value >> 16) & 0xFF),
        UInt8((value >> 8) & 0xFF),
        UInt8(value & 0xFF)
    ]
}

func decodeBigEndianUInt16(_ data: Data) -> Int {
    let high = Int(data[data.startIndex]) << 8
    let low = Int(data[data.index(after: data.startIndex)])
    return high | low
}

func decodeBigEndianUInt32(_ data: Data) -> Int {
    let i0 = data.startIndex
    let i1 = data.index(after: i0)
    let i2 = data.index(after: i1)
    let i3 = data.index(after: i2)
    let value = (UInt32(data[i0]) << 24)
        | (UInt32(data[i1]) << 16)
        | (UInt32(data[i2]) << 8)
        | UInt32(data[i3])
    return Int(value)
}
