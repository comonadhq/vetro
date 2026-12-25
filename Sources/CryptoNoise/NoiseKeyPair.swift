import CryptoKit
import Foundation

public struct NoisePublicKey: Equatable, Hashable, Sendable {
    public static let byteCount = 32

    public let rawBytes: Data

    public init(rawBytes: Data) throws(NoiseError) {
        guard rawBytes.count == Self.byteCount else {
            throw .invalidKeyLength(expected: Self.byteCount, actual: rawBytes.count)
        }
        self.rawBytes = rawBytes
    }

    public init(hexString: String) throws(NoiseError) {
        let bytes = try NoiseEncoding.decodeHex(hexString)
        try self.init(rawBytes: bytes)
    }

    public var hexString: String {
        NoiseEncoding.encodeHex(rawBytes)
    }

    public var base64URLString: String {
        NoiseEncoding.encodeBase64URL(rawBytes)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        NoiseEncoding.constantTimeEquals(lhs.rawBytes, rhs.rawBytes)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(rawBytes)
    }
}

public struct NoisePrivateKey: Sendable {
    public static let byteCount = 32

    private let key: Curve25519.KeyAgreement.PrivateKey

    public init() {
        key = Curve25519.KeyAgreement.PrivateKey()
    }

    public init(rawBytes: Data) throws(NoiseError) {
        guard rawBytes.count == Self.byteCount else {
            throw .invalidKeyLength(expected: Self.byteCount, actual: rawBytes.count)
        }
        do {
            key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: rawBytes)
        } catch {
            throw .keyAgreementFailed
        }
    }

    public init(hexString: String) throws(NoiseError) {
        let bytes = try NoiseEncoding.decodeHex(hexString)
        try self.init(rawBytes: bytes)
    }

    public var rawRepresentation: Data {
        key.rawRepresentation
    }

    public var publicKey: NoisePublicKey {
        do {
            return try NoisePublicKey(rawBytes: key.publicKey.rawRepresentation)
        } catch {
            preconditionFailure("A Curve25519 public key must be 32 bytes.")
        }
    }

    public func derivedKey(
        with remotePublicKey: NoisePublicKey,
        salt: Data,
        label: Data,
        byteCount: Int
    ) throws(NoiseError) -> SymmetricKey {
        try sharedSecret(with: remotePublicKey).hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: label,
            outputByteCount: byteCount
        )
    }

    func sharedSecret(with remotePublicKey: NoisePublicKey) throws(NoiseError) -> SharedSecret {
        let secret: SharedSecret
        do {
            let peerKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remotePublicKey.rawBytes)
            secret = try key.sharedSecretFromKeyAgreement(with: peerKey)
        } catch {
            throw .keyAgreementFailed
        }
        guard secret.withUnsafeBytes({ $0.reduce(0, |) }) != 0 else {
            throw .keyAgreementFailed
        }
        return secret
    }
}

public struct NoisePreSharedKey: Equatable, Sendable {
    public static let byteCount = 32

    public let rawBytes: Data

    public init(rawBytes: Data) throws(NoiseError) {
        guard rawBytes.count == Self.byteCount else {
            throw .invalidPskLength(expected: Self.byteCount, actual: rawBytes.count)
        }
        self.rawBytes = rawBytes
    }

    public init(hexString: String) throws(NoiseError) {
        let bytes = try NoiseEncoding.decodeHex(hexString)
        try self.init(rawBytes: bytes)
    }

    public static func generate() -> Self {
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        do {
            return try Self(rawBytes: bytes)
        } catch {
            preconditionFailure("256-bit SymmetricKey must be 32 bytes.")
        }
    }

    public var base64URLString: String {
        NoiseEncoding.encodeBase64URL(rawBytes)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        NoiseEncoding.constantTimeEquals(lhs.rawBytes, rhs.rawBytes)
    }
}

public enum NoiseEncoding {
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    public static func encodeHex(_ data: Data) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(data.count * 2)
        for byte in data {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    public static func decodeHex(_ hex: String) throws(NoiseError) -> Data {
        let utf8 = Array(hex.utf8)
        guard utf8.count.isMultiple(of: 2) else {
            throw .invalidHexString
        }
        var output = Data()
        output.reserveCapacity(utf8.count / 2)
        var index = 0
        while index < utf8.count {
            guard let high = nibble(from: utf8[index]),
                  let low = nibble(from: utf8[index + 1])
            else {
                throw .invalidHexString
            }
            output.append((high << 4) | low)
            index += 2
        }
        return output
    }

    public static func encodeBase64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decodeBase64URL(_ encoded: String) throws(NoiseError) -> Data {
        guard !encoded.isEmpty else {
            throw .invalidBase64URL
        }
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 {
            throw .invalidBase64URL
        }
        if remainder > 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let decoded = Data(base64Encoded: base64) else {
            throw .invalidBase64URL
        }
        return decoded
    }

    public static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        var accumulator: UInt8 = 0
        for (leftByte, rightByte) in zip(lhs, rhs) {
            accumulator |= leftByte ^ rightByte
        }
        return accumulator == 0
    }

    private static func nibble(from ascii: UInt8) -> UInt8? {
        switch ascii {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"):
            ascii - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"):
            ascii - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"):
            ascii - UInt8(ascii: "A") + 10
        default:
            nil
        }
    }
}
