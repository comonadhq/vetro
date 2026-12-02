import CryptoKit
import Foundation

struct SymmetricState: Sendable {
    private static let hashLength = 32

    private var cipherState: CipherState
    private var chainingKey: Data
    private(set) var handshakeHash: Data

    init(protocolName: String) {
        let nameData = Data(protocolName.utf8)
        let initialHash: Data
        if nameData.count <= Self.hashLength {
            var padded = nameData
            padded.append(Data(repeating: 0, count: Self.hashLength - nameData.count))
            initialHash = padded
        } else {
            initialHash = Data(SHA256.hash(data: nameData))
        }
        handshakeHash = initialHash
        chainingKey = initialHash
        do {
            cipherState = try CipherState(keyBytes: nil)
        } catch {
            preconditionFailure("Empty CipherState initialization cannot fail.")
        }
    }

    mutating func mixKey(_ inputKeyMaterial: Data) throws(NoiseError) {
        let (nextChainingKey, tempKey) = Self.hkdf2(chainingKey: chainingKey, inputKeyMaterial: inputKeyMaterial)
        chainingKey = nextChainingKey
        try cipherState.initializeKey(tempKey)
    }

    mutating func mixHash(_ data: Data) {
        var hasher = SHA256()
        hasher.update(data: handshakeHash)
        hasher.update(data: data)
        handshakeHash = Data(hasher.finalize())
    }

    struct HKDF3Output: Sendable {
        let chainingKey: Data
        let tempHash: Data
        let tempKey: Data
    }

    mutating func mixKeyAndHash(_ inputKeyMaterial: Data) throws(NoiseError) {
        let derived = Self.hkdf3(
            chainingKey: chainingKey,
            inputKeyMaterial: inputKeyMaterial
        )
        chainingKey = derived.chainingKey
        mixHash(derived.tempHash)
        try cipherState.initializeKey(derived.tempKey)
    }

    mutating func encryptAndHash(_ plaintext: Data) throws(NoiseError) -> Data {
        let ciphertext = try cipherState.encryptWithAd(handshakeHash, plaintext: plaintext)
        mixHash(ciphertext)
        return ciphertext
    }

    mutating func decryptAndHash(_ ciphertext: Data) throws(NoiseError) -> Data {
        let plaintext = try cipherState.decryptWithAd(handshakeHash, ciphertext: ciphertext)
        mixHash(ciphertext)
        return plaintext
    }

    struct DualWebSocketSubkeyMaterial: Sendable {
        let initiatorKey: Data
        let responderKey: Data
        let bindingToken: Data
    }

    func split() throws(NoiseError) -> (CipherState, CipherState) {
        let (tempKey1, tempKey2) = Self.hkdf2(chainingKey: chainingKey, inputKeyMaterial: Data())
        let c1 = try CipherState(keyBytes: tempKey1)
        let c2 = try CipherState(keyBytes: tempKey2)
        return (c1, c2)
    }

    func deriveDualWebSocketSubkeys(
        domain: Data = Data("vetro-dual-wss-media-v1".utf8)
    ) -> DualWebSocketSubkeyMaterial {
        var saltInput = handshakeHash
        saltInput.append(domain)
        let prk = Self.hmacSHA256(key: chainingKey, data: saltInput)
        let derived = Self.hkdf3(chainingKey: prk, inputKeyMaterial: domain)
        return DualWebSocketSubkeyMaterial(
            initiatorKey: derived.chainingKey,
            responderKey: derived.tempHash,
            bindingToken: derived.tempKey
        )
    }

    static func hkdf2(chainingKey: Data, inputKeyMaterial: Data) -> (Data, Data) {
        let tempKey = hmacSHA256(key: chainingKey, data: inputKeyMaterial)
        let output1 = hmacSHA256(key: tempKey, data: Data([0x01]))
        var input2 = output1
        input2.append(0x02)
        let output2 = hmacSHA256(key: tempKey, data: input2)
        return (output1, output2)
    }

    static func hkdf3(chainingKey: Data, inputKeyMaterial: Data) -> HKDF3Output {
        let tempKey = hmacSHA256(key: chainingKey, data: inputKeyMaterial)
        let output1 = hmacSHA256(key: tempKey, data: Data([0x01]))
        var input2 = output1
        input2.append(0x02)
        let output2 = hmacSHA256(key: tempKey, data: input2)
        var input3 = output2
        input3.append(0x03)
        let output3 = hmacSHA256(key: tempKey, data: input3)
        return HKDF3Output(chainingKey: output1, tempHash: output2, tempKey: output3)
    }

    private static func hmacSHA256(key: Data, data: Data) -> Data {
        let symmetricKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: symmetricKey)
        return Data(mac)
    }
}
