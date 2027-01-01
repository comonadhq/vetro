import CoreProtocol
import CryptoNoise
import Foundation

public enum HandshakeClientMessage: Equatable, Sendable {
    public static let maxPowerActionNoiseMessage1Bytes = 256
    public static let maxStatusNoiseMessage1Bytes = maxPowerActionNoiseMessage1Bytes
    public static let maxWordLineNoiseMessage1Bytes = maxPowerActionNoiseMessage1Bytes
    public static let maxEncodedBytes = 1
        + PairingTicket.ticketIDByteCount
        + 2
        + HandshakeState.maxHandshakeMessageBytes

    case pairing(ticketID: Data, noiseMessage1: Data)
    case reconnect(noiseMessage1: Data)
    case probe(noiseMessage1: Data)
    case powerAction(noiseMessage1: Data)
    case status(noiseMessage1: Data)
    case wordLine(noiseMessage1: Data)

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
        case let .powerAction(message1):
            return try encodeModeWithMessage(
                .powerAction,
                message1: message1,
                maxBytes: Self.maxPowerActionNoiseMessage1Bytes
            )
        case let .status(message1):
            return try encodeModeWithMessage(.status, message1: message1, maxBytes: Self.maxStatusNoiseMessage1Bytes)
        case let .wordLine(message1):
            return try encodeModeWithMessage(
                .wordLine,
                message1: message1,
                maxBytes: Self.maxWordLineNoiseMessage1Bytes
            )
        }
    }

    public static func decode(_ data: Data) throws(NetworkAdapterError) -> Self {
        guard let modeByte = data.first, let mode = HandshakeWireMode(rawValue: modeByte) else {
            throw .invalidHandshakeHeader
        }
        var cursor = data.index(after: data.startIndex)
        switch mode {
        case .pairing:
            let ticketLength = PairingTicket.ticketIDByteCount
            guard data.distance(from: cursor, to: data.endIndex) >= ticketLength + 2 else {
                throw .invalidHandshakeHeader
            }
            let ticketEnd = data.index(cursor, offsetBy: ticketLength)
            let ticketID = Data(data[cursor ..< ticketEnd])
            cursor = ticketEnd
            let message1 = try decodeTrailingLengthPrefixedMessage(in: data, from: cursor)
            return .pairing(ticketID: ticketID, noiseMessage1: message1)
        case .reconnect:
            let message1 = try decodeTrailingLengthPrefixedMessage(in: data, from: cursor)
            return .reconnect(noiseMessage1: message1)
        case .probe:
            let message1 = try decodeTrailingLengthPrefixedMessage(in: data, from: cursor)
            return .probe(noiseMessage1: message1)
        case .powerAction:
            let message1 = try decodeTrailingLengthPrefixedMessage(
                in: data,
                from: cursor,
                maxBytes: Self.maxPowerActionNoiseMessage1Bytes
            )
            return .powerAction(noiseMessage1: message1)
        case .status:
            let message1 = try decodeTrailingLengthPrefixedMessage(
                in: data,
                from: cursor,
                maxBytes: Self.maxStatusNoiseMessage1Bytes
            )
            return .status(noiseMessage1: message1)
        case .wordLine:
            let message1 = try decodeTrailingLengthPrefixedMessage(
                in: data,
                from: cursor,
                maxBytes: Self.maxWordLineNoiseMessage1Bytes
            )
            return .wordLine(noiseMessage1: message1)
        }
    }

    private static func decodeTrailingLengthPrefixedMessage(
        in data: Data,
        from start: Data.Index,
        maxBytes: Int = HandshakeState.maxHandshakeMessageBytes
    ) throws(NetworkAdapterError) -> Data {
        guard data.distance(from: start, to: data.endIndex) >= 2 else {
            throw .invalidHandshakeHeader
        }
        let lengthEnd = data.index(start, offsetBy: 2)
        let length = decodeBigEndianUInt16(Data(data[start ..< lengthEnd]))
        guard length <= maxBytes else {
            throw .messageTooLarge(maxBytes: maxBytes, actual: length)
        }
        guard data.distance(from: lengthEnd, to: data.endIndex) == length else {
            throw .invalidHandshakeHeader
        }
        return Data(data[lengthEnd ..< data.endIndex])
    }

    private func encodeModeWithMessage(
        _ mode: HandshakeWireMode,
        message1: Data,
        maxBytes: Int = HandshakeState.maxHandshakeMessageBytes
    ) throws(NetworkAdapterError) -> Data {
        guard message1.count <= maxBytes else {
            throw .messageTooLarge(maxBytes: maxBytes, actual: message1.count)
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

    public static func decode(_ data: Data) throws(NetworkAdapterError) -> Self {
        guard let statusByte = data.first else {
            throw .invalidHandshakeHeader
        }
        let restStart = data.index(after: data.startIndex)
        if statusByte == acceptedStatusByte {
            guard data.distance(from: restStart, to: data.endIndex) >= 2 else {
                throw .invalidHandshakeHeader
            }
            let lengthEnd = data.index(restStart, offsetBy: 2)
            let length = decodeBigEndianUInt16(Data(data[restStart ..< lengthEnd]))
            guard length <= HandshakeState.maxHandshakeMessageBytes,
                  data.distance(from: lengthEnd, to: data.endIndex) == length
            else {
                throw .invalidHandshakeHeader
            }
            return .accepted(noiseMessage2: Data(data[lengthEnd ..< data.endIndex]))
        }
        guard data.count == 1, let code = HandshakeRejectionCode(rawValue: statusByte) else {
            throw .invalidHandshakeHeader
        }
        return .rejected(code)
    }
}

public enum HandshakeConfirmation {
    public static let maxConfirmationCiphertextBytes = 128
    public static let clientTag = Data("vetro-confirm-v1".utf8)
    public static let serverReadyPrefix = "vetro-ready-v"
    public static let serverReadyTag = Data("\(serverReadyPrefix)\(ControlMessage.currentProtocolVersion)".utf8)
    public static let serverRejectTag = Data("vetro-reject-v1".utf8)
    public static let mediaBindTag = Data("vetro-media-bind-v1".utf8)
    public static let mediaReadyPrefix = "vetro-media-ready-v"
    public static let mediaReadyTag = Data("\(mediaReadyPrefix)\(ControlMessage.currentProtocolVersion)".utf8)
    public static let mediaProbeTag = Data("vetro-media-probe-v1".utf8)
    public static let mediaProbeReadyPrefix = "vetro-media-probe-ok-v"
    public static let mediaProbeReadyTag = Data(
        "\(mediaProbeReadyPrefix)\(ControlMessage.currentProtocolVersion)".utf8
    )
    public static let powerActionClientTag = Data("vetro-power-confirm-v1".utf8)
    public static let powerActionReadyPrefix = "vetro-power-ready-v"
    public static let powerActionReadyTag = Data(
        "\(powerActionReadyPrefix)\(ControlMessage.currentProtocolVersion)".utf8
    )
    public static let statusClientTag = Data("vetro-status-confirm-v1".utf8)
    public static let statusReadyPrefix = "vetro-status-ready-v"
    public static let statusReadyTag = Data("\(statusReadyPrefix)\(ControlMessage.currentProtocolVersion)".utf8)
    public static let wordLineClientTag = Data("vetro-words-confirm-v1".utf8)
    public static let wordLineReadyPrefix = "vetro-words-ready-v"
    public static let wordLineReadyTag = Data("\(wordLineReadyPrefix)\(ControlMessage.currentProtocolVersion)".utf8)

    public static func verifyServerTag(
        _ plaintext: Data,
        expected: Data,
        versionPrefix: String
    ) throws(NetworkAdapterError) {
        if plaintext == expected {
            return
        }
        if let text = String(data: plaintext, encoding: .utf8),
           text.hasPrefix(versionPrefix),
           let version = UInt16(text.dropFirst(versionPrefix.count)),
           version > 0,
           version != ControlMessage.currentProtocolVersion {
            throw .protocolViolation(.unsupportedProtocolVersion(version))
        }
        throw .noise(.authenticationFailed)
    }
}

public enum DualWebSocketMediaBindMode: UInt8, Equatable, Sendable {
    case session = 0x01
    case probe = 0x02
}

public struct DualWebSocketMediaBindMessage: Equatable, Sendable {
    public static let maxProofBytes = HandshakeConfirmation.maxConfirmationCiphertextBytes
    public static let maxEncodedBytes = 1 + DualWebSocketSubsession.bindIDByteCount + maxProofBytes

    public let mode: DualWebSocketMediaBindMode
    public let bindID: Data
    public let encryptedProof: Data

    public init(mode: DualWebSocketMediaBindMode, bindID: Data, encryptedProof: Data) {
        self.mode = mode
        self.bindID = bindID
        self.encryptedProof = encryptedProof
    }

    public func encode() throws(NetworkAdapterError) -> Data {
        guard bindID.count == DualWebSocketSubsession.bindIDByteCount,
              !encryptedProof.isEmpty,
              encryptedProof.count <= Self.maxProofBytes
        else {
            throw .invalidHandshakeHeader
        }
        var data = Data(capacity: 1 + bindID.count + encryptedProof.count)
        data.append(mode.rawValue)
        data.append(bindID)
        data.append(encryptedProof)
        return data
    }

    public static func decode(_ data: Data) throws(NetworkAdapterError) -> Self {
        let minCount = 1 + DualWebSocketSubsession.bindIDByteCount + CipherState.tagByteCount
        guard data.count >= minCount,
              data.count <= Self.maxEncodedBytes,
              let modeByte = data.first,
              let mode = DualWebSocketMediaBindMode(rawValue: modeByte)
        else {
            throw .invalidHandshakeHeader
        }
        let idStart = data.index(after: data.startIndex)
        let idEnd = data.index(idStart, offsetBy: DualWebSocketSubsession.bindIDByteCount)
        return Self(
            mode: mode,
            bindID: Data(data[idStart ..< idEnd]),
            encryptedProof: Data(data[idEnd ..< data.endIndex])
        )
    }
}

public enum HandshakeFinalResponse: Equatable, Sendable {
    case ready(encryptedAck: Data)
    case authenticatedRejection(encryptedCode: Data)
    case rejected(HandshakeRejectionCode)

    private static let readyStatusByte: UInt8 = 0x00
    private static let authenticatedRejectionStatusByte: UInt8 = 0x01

    public func encode() throws(NetworkAdapterError) -> Data {
        switch self {
        case let .ready(encryptedAck):
            try encodeLengthPrefixed(statusByte: Self.readyStatusByte, payload: encryptedAck)
        case let .authenticatedRejection(encryptedCode):
            try encodeLengthPrefixed(
                statusByte: Self.authenticatedRejectionStatusByte,
                payload: encryptedCode
            )
        case let .rejected(code):
            Data([code.rawValue])
        }
    }

    public static func read(from channel: QuicStreamChannel) async throws(NetworkAdapterError) -> Self {
        let statusData = try await channel.readExact(count: 1)
        guard let statusByte = statusData.first else {
            throw .connectionClosed
        }
        if statusByte == readyStatusByte || statusByte == authenticatedRejectionStatusByte {
            let lengthBytes = try await channel.readExact(count: 2)
            let length = decodeBigEndianUInt16(lengthBytes)
            guard length <= HandshakeState.maxHandshakeMessageBytes else {
                throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: length)
            }
            let payload = try await channel.readExact(count: length)
            return statusByte == readyStatusByte
                ? .ready(encryptedAck: payload)
                : .authenticatedRejection(encryptedCode: payload)
        }
        guard let code = HandshakeRejectionCode(rawValue: statusByte) else {
            throw .invalidHandshakeHeader
        }
        return .rejected(code)
    }

    public static func decode(_ data: Data) throws(NetworkAdapterError) -> Self {
        guard let statusByte = data.first else {
            throw .invalidHandshakeHeader
        }
        let restStart = data.index(after: data.startIndex)
        if statusByte == readyStatusByte || statusByte == authenticatedRejectionStatusByte {
            guard data.distance(from: restStart, to: data.endIndex) >= 2 else {
                throw .invalidHandshakeHeader
            }
            let lengthEnd = data.index(restStart, offsetBy: 2)
            let length = decodeBigEndianUInt16(Data(data[restStart ..< lengthEnd]))
            guard length <= HandshakeState.maxHandshakeMessageBytes,
                  data.distance(from: lengthEnd, to: data.endIndex) == length
            else {
                throw .invalidHandshakeHeader
            }
            let payload = Data(data[lengthEnd ..< data.endIndex])
            return statusByte == readyStatusByte
                ? .ready(encryptedAck: payload)
                : .authenticatedRejection(encryptedCode: payload)
        }
        guard data.count == 1, let code = HandshakeRejectionCode(rawValue: statusByte) else {
            throw .invalidHandshakeHeader
        }
        return .rejected(code)
    }

    private func encodeLengthPrefixed(statusByte: UInt8, payload: Data) throws(NetworkAdapterError) -> Data {
        guard payload.count <= HandshakeState.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: HandshakeState.maxHandshakeMessageBytes, actual: payload.count)
        }
        var data = Data(capacity: 3 + payload.count)
        data.append(statusByte)
        data.append(contentsOf: bigEndianUInt16(UInt16(payload.count)))
        data.append(payload)
        return data
    }
}

func verifyClientHandshakeConfirmationBytes(
    _ ciphertext: Data,
    expectedTag: Data = HandshakeConfirmation.clientTag,
    transport: inout TransportSession
) throws(NetworkAdapterError) {
    let plaintext: Data
    do {
        plaintext = try transport.decrypt(ciphertext)
    } catch {
        throw .noise(error)
    }
    guard plaintext == expectedTag else {
        throw .noise(.authenticationFailed)
    }
}

func encodeServerHandshakeReady(
    tag: Data = HandshakeConfirmation.serverReadyTag,
    transport: inout TransportSession
) throws(NetworkAdapterError) -> Data {
    let encryptedAck: Data
    do {
        encryptedAck = try transport.encrypt(tag)
    } catch {
        throw .noise(error)
    }
    return try HandshakeFinalResponse.ready(encryptedAck: encryptedAck).encode()
}

func encodeServerAuthenticatedRejection(
    _ code: HandshakeRejectionCode,
    transport: inout TransportSession
) throws(NetworkAdapterError) -> Data {
    var payload = HandshakeConfirmation.serverRejectTag
    payload.append(code.rawValue)
    let encryptedCode: Data
    do {
        encryptedCode = try transport.encrypt(payload)
    } catch {
        throw .noise(error)
    }
    return try HandshakeFinalResponse.authenticatedRejection(encryptedCode: encryptedCode).encode()
}

func decodeServerAuthenticatedRejection(
    _ encryptedCode: Data,
    transport: inout TransportSession
) throws(NetworkAdapterError) -> HandshakeRejectionCode {
    let plaintext: Data
    do {
        plaintext = try transport.decrypt(encryptedCode)
    } catch {
        throw .noise(error)
    }
    let tag = HandshakeConfirmation.serverRejectTag
    guard plaintext.count == tag.count + 1,
          plaintext.starts(with: tag),
          let codeByte = plaintext.last,
          let code = HandshakeRejectionCode(rawValue: codeByte)
    else {
        throw .noise(.authenticationFailed)
    }
    return code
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
