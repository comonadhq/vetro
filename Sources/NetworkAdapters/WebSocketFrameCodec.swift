import CryptoKit
import Foundation

public enum WebSocketOpcode: UInt8, Equatable, Sendable {
    case continuation = 0x0
    case text = 0x1
    case binary = 0x2
    case close = 0x8
    case ping = 0x9
    case pong = 0xA

    public var isControl: Bool {
        rawValue >= 0x8
    }
}

public struct WebSocketFrame: Equatable, Sendable {
    public let fin: Bool
    public let opcode: WebSocketOpcode
    public let payload: Data

    public init(fin: Bool = true, opcode: WebSocketOpcode, payload: Data) {
        self.fin = fin
        self.opcode = opcode
        self.payload = payload
    }
}

public struct WebSocketHTTPRequest: Equatable, Sendable {
    public let method: String
    public let path: String
    public let rawTarget: String
    public let headers: [String: String]

    public var webSocketKey: String? {
        headers["sec-websocket-key"]
    }
}

public enum WebSocketHTTPCodec {
    public static let maxHeaderBytes = 16 * 1024
    private static let rfc6455GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    private static let headerTerminator = Data("\r\n\r\n".utf8)

    public static func headerEndIndex(in buffer: Data) -> Data.Index? {
        buffer.range(of: headerTerminator)?.upperBound
    }

    public static func parseHTTPRequest(_ data: Data) throws(NetworkAdapterError) -> WebSocketHTTPRequest {
        guard data.count <= maxHeaderBytes else {
            throw .messageTooLarge(maxBytes: maxHeaderBytes, actual: data.count)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw .invalidHandshakeHeader
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            throw .invalidHandshakeHeader
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "GET", parts[2] == "HTTP/1.1" else {
            throw .invalidHandshakeHeader
        }
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? rawTarget
        guard path.hasPrefix("/") else {
            throw .invalidHandshakeHeader
        }
        let headers = try parseHeaders(lines.dropFirst())
        return WebSocketHTTPRequest(method: "GET", path: path, rawTarget: rawTarget, headers: headers)
    }

    public static func parseUpgradeRequest(_ data: Data) throws(NetworkAdapterError) -> WebSocketHTTPRequest {
        let request = try parseHTTPRequest(data)
        try validateUpgradeHeaders(request.headers)
        return request
    }

    public static func validateUpgradeHeaders(_ headers: [String: String]) throws(NetworkAdapterError) {
        let upgrade = headers["upgrade"]?.lowercased() ?? ""
        let connectionTokens = (headers["connection"] ?? "")
            .lowercased()
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let version = headers["sec-websocket-version"] ?? ""
        let key = headers["sec-websocket-key"] ?? ""
        guard upgrade == "websocket",
              connectionTokens.contains("upgrade"),
              version == "13",
              let decodedKey = Data(base64Encoded: key),
              decodedKey.count == 16,
              decodedKey.base64EncodedString() == key
        else {
            throw .invalidHandshakeHeader
        }
    }

    public static func redirectResponse(location: String) -> Data {
        let response = [
            "HTTP/1.1 302 Found",
            "Location: \(location)",
            "Cache-Control: no-store",
            "Pragma: no-cache",
            "Content-Length: 0",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        return Data(response.utf8)
    }

    public static func acceptResponse(forKey key: String) -> Data {
        let combined = Data((key + rfc6455GUID).utf8)
        let digest = Data(Insecure.SHA1.hash(data: combined))
        let acceptValue = digest.base64EncodedString()
        let response = [
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Accept: \(acceptValue)",
            "",
            ""
        ].joined(separator: "\r\n")
        return Data(response.utf8)
    }

    public static func errorResponse(statusCode: Int, reason: String, body: String = "") -> Data {
        let bodyBytes = Data(body.utf8)
        let response = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(bodyBytes.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var data = Data(response.utf8)
        data.append(bodyBytes)
        return data
    }

    private static func parseHeaders(
        _ lines: ArraySlice<String>
    ) throws(NetworkAdapterError) -> [String: String] {
        var headers: [String: String] = [:]
        for line in lines {
            if line.isEmpty {
                break
            }
            guard let colonIndex = line.firstIndex(of: ":") else {
                throw .invalidHandshakeHeader
            }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                throw .invalidHandshakeHeader
            }
            if let existing = headers[key] {
                let separator = key == "cookie" ? "; " : ", "
                headers[key] = "\(existing)\(separator)\(value)"
            } else {
                headers[key] = value
            }
        }
        return headers
    }
}

public enum WebSocketFrameCodec {
    public static let defaultMaxFrameBytes = 4 * 1024 * 1024 + 65536
    private static let maxControlPayloadBytes = 125

    public static func encodeFrame(
        opcode: WebSocketOpcode,
        payload: Data,
        fin: Bool = true,
        maskKey: [UInt8]? = nil
    ) throws(NetworkAdapterError) -> Data {
        if opcode.isControl {
            guard fin, payload.count <= maxControlPayloadBytes else {
                throw .invalidHandshakeHeader
            }
        }
        var header = Data()
        header.reserveCapacity(14 + payload.count)
        let firstByte: UInt8 = (fin ? 0x80 : 0x00) | opcode.rawValue
        header.append(firstByte)

        let maskBit: UInt8 = maskKey != nil ? 0x80 : 0x00
        let length = payload.count
        if length <= 125 {
            header.append(maskBit | UInt8(length))
        } else if length <= Int(UInt16.max) {
            header.append(maskBit | 126)
            header.append(contentsOf: bigEndianUInt16(UInt16(length)))
        } else {
            header.append(maskBit | 127)
            let len64 = UInt64(length)
            for shift in stride(from: 56, through: 0, by: -8) {
                header.append(UInt8((len64 >> shift) & 0xFF))
            }
        }

        if let maskKey {
            guard maskKey.count == 4 else {
                throw .invalidHandshakeHeader
            }
            header.append(contentsOf: maskKey)
            var masked = payload
            applyMask(maskKey, to: &masked)
            header.append(masked)
        } else {
            header.append(payload)
        }
        return header
    }

    public static func decodeNextFrame(
        from buffer: inout Data,
        requireMasked: Bool,
        maxPayloadBytes: Int = defaultMaxFrameBytes
    ) throws(NetworkAdapterError) -> WebSocketFrame? {
        guard buffer.count >= 2 else {
            return nil
        }
        let b0 = buffer[buffer.startIndex]
        let b1 = buffer[buffer.index(after: buffer.startIndex)]
        guard (b0 & 0x70) == 0, let opcode = WebSocketOpcode(rawValue: b0 & 0x0F) else {
            throw .invalidHandshakeHeader
        }
        let fin = (b0 & 0x80) != 0
        let masked = (b1 & 0x80) != 0
        guard !requireMasked || masked else {
            throw .invalidHandshakeHeader
        }
        guard let header = try decodePayloadLength(in: buffer, secondByte: b1, maxPayloadBytes: maxPayloadBytes) else {
            return nil
        }
        if opcode.isControl {
            guard fin, header.payloadLength <= maxControlPayloadBytes else {
                throw .invalidHandshakeHeader
            }
        }
        let maskByteCount = masked ? 4 : 0
        let totalFrameBytes = header.headerByteCount + maskByteCount + header.payloadLength
        guard buffer.count >= totalFrameBytes else {
            return nil
        }

        let maskStart = buffer.index(buffer.startIndex, offsetBy: header.headerByteCount)
        let payloadStart = buffer.index(maskStart, offsetBy: maskByteCount)
        let frameEnd = buffer.index(payloadStart, offsetBy: header.payloadLength)
        var payload = Data(buffer[payloadStart ..< frameEnd])
        if masked {
            let maskKey = Array(buffer[maskStart ..< payloadStart])
            applyMask(maskKey, to: &payload)
        }
        buffer.removeSubrange(buffer.startIndex ..< frameEnd)
        return WebSocketFrame(fin: fin, opcode: opcode, payload: payload)
    }

    private struct DecodedLengthHeader {
        let headerByteCount: Int
        let payloadLength: Int
    }

    private static func decodePayloadLength(
        in buffer: Data,
        secondByte: UInt8,
        maxPayloadBytes: Int
    ) throws(NetworkAdapterError) -> DecodedLengthHeader? {
        let rawLen = Int(secondByte & 0x7F)
        let headerByteCount: Int
        let payloadLength: Int
        if rawLen <= 125 {
            headerByteCount = 2
            payloadLength = rawLen
        } else if rawLen == 126 {
            guard buffer.count >= 4 else {
                return nil
            }
            headerByteCount = 4
            let start = buffer.index(buffer.startIndex, offsetBy: 2)
            let end = buffer.index(start, offsetBy: 2)
            payloadLength = decodeBigEndianUInt16(Data(buffer[start ..< end]))
            guard payloadLength >= 126 else {
                throw .invalidHandshakeHeader
            }
        } else {
            guard buffer.count >= 10 else {
                return nil
            }
            headerByteCount = 10
            var length64: UInt64 = 0
            for offset in 2 ..< 10 {
                let idx = buffer.index(buffer.startIndex, offsetBy: offset)
                length64 = (length64 << 8) | UInt64(buffer[idx])
            }
            guard (length64 & 0x8000_0000_0000_0000) == 0,
                  length64 >= 65536
            else {
                throw .invalidHandshakeHeader
            }
            guard length64 <= UInt64(maxPayloadBytes) else {
                throw .messageTooLarge(
                    maxBytes: maxPayloadBytes,
                    actual: Int(min(length64, UInt64(Int.max)))
                )
            }
            payloadLength = Int(length64)
        }
        guard payloadLength <= maxPayloadBytes else {
            throw .messageTooLarge(maxBytes: maxPayloadBytes, actual: payloadLength)
        }
        return DecodedLengthHeader(headerByteCount: headerByteCount, payloadLength: payloadLength)
    }

    private static func applyMask(_ maskKey: [UInt8], to data: inout Data) {
        data.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return
            }
            for index in 0 ..< rawBuffer.count {
                base[index] ^= maskKey[index & 3]
            }
        }
    }
}
