import CryptoKit
import Foundation
import Security

/// Ephemeral self-signed P-256 identity used solely for outer QUIC TLS framing.
/// Application authentication and confidentiality come exclusively from CryptoNoise.
public struct EphemeralQuicIdentity: @unchecked Sendable {
    public let secIdentity: SecIdentity
    public let certificateDER: Data

    public static func generate(commonName: String = "vetro.local") throws(NetworkAdapterError) -> Self {
        let signingKey = P256.Signing.PrivateKey()
        let publicKeyBytes = Data([0x04]) + signingKey.publicKey.rawRepresentation
        let certificateDER = try buildSelfSignedCertificate(
            signingKey: signingKey,
            publicKeyBytes: publicKeyBytes,
            commonName: commonName
        )
        guard let certificate = SecCertificateCreateWithData(nil, certificateDER as CFData) else {
            throw .identityGenerationFailed("SecCertificateCreateWithData returned nil")
        }
        let keyAttributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits as String: 256
        ]
        var unmanagedError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateWithData(
            signingKey.x963Representation as CFData,
            keyAttributes as CFDictionary,
            &unmanagedError
        ) else {
            let reason = unmanagedError?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw .identityGenerationFailed("SecKeyCreateWithData failed: \(reason)")
        }
        guard let secIdentity = SecIdentityCreate(nil, certificate, privateKey) else {
            throw .identityGenerationFailed("SecIdentityCreate returned nil")
        }
        return Self(secIdentity: secIdentity, certificateDER: certificateDER)
    }

    private static func buildSelfSignedCertificate(
        signingKey: P256.Signing.PrivateKey,
        publicKeyBytes: Data,
        commonName: String
    ) throws(NetworkAdapterError) -> Data {
        let sigAlg = DER.sequence([DER.oid(OID.ecdsaWithSHA256)])
        let subject = DER.sequence([
            DER.set([DER.sequence([DER.oid(OID.commonName), DER.utf8String(commonName)])])
        ])
        let validity = DER.sequence([DER.utcTime("250101000000Z"), DER.utcTime("350101000000Z")])
        let spki = DER.sequence([
            DER.sequence([DER.oid(OID.ecPublicKey), DER.oid(OID.prime256v1)]),
            DER.bitString(publicKeyBytes)
        ])
        let tbs = DER.sequence([
            DER.context(0, DER.integer(2)),
            DER.integer(1),
            sigAlg,
            subject,
            validity,
            subject,
            spki
        ])
        let signatureDER: Data
        do {
            signatureDER = try signingKey.signature(for: tbs).derRepresentation
        } catch {
            throw .identityGenerationFailed("ecdsa signing failed")
        }
        return DER.sequence([tbs, sigAlg, DER.bitString(signatureDER)])
    }
}

private enum OID {
    static let ecPublicKey: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
    static let prime256v1: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]
    static let ecdsaWithSHA256: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]
    static let commonName: [UInt8] = [0x55, 0x04, 0x03]
}

private enum DER {
    static func length(_ count: Int) -> Data {
        if count < 0x80 {
            return Data([UInt8(count)])
        }
        var bytes: [UInt8] = []
        var value = count
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return Data([UInt8(0x80 | bytes.count)] + bytes)
    }

    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        var result = Data([tag])
        result.append(length(content.count))
        result.append(content)
        return result
    }

    static func sequence(_ items: [Data]) -> Data {
        tlv(0x30, items.reduce(Data(), +))
    }

    static func set(_ items: [Data]) -> Data {
        tlv(0x31, items.reduce(Data(), +))
    }

    static func context(_ tag: UInt8, _ inner: Data) -> Data {
        tlv(0xA0 | tag, inner)
    }

    static func oid(_ bytes: [UInt8]) -> Data {
        tlv(0x06, Data(bytes))
    }

    static func bitString(_ data: Data) -> Data {
        var body = Data([0x00])
        body.append(data)
        return tlv(0x03, body)
    }

    static func utf8String(_ value: String) -> Data {
        tlv(0x0C, Data(value.utf8))
    }

    static func utcTime(_ value: String) -> Data {
        tlv(0x17, Data(value.utf8))
    }

    static func integer(_ value: Int) -> Data {
        if value == 0 {
            return tlv(0x02, Data([0x00]))
        }
        var bytes: [UInt8] = []
        var remaining = value
        while remaining > 0 {
            bytes.insert(UInt8(remaining & 0xFF), at: 0)
            remaining >>= 8
        }
        if let first = bytes.first, (first & 0x80) != 0 {
            bytes.insert(0x00, at: 0)
        }
        return tlv(0x02, Data(bytes))
    }
}
