import CryptoKit
import Foundation

struct SymmetricState: Sendable {
    private static let hashLength = 32

    private var cipherState: CipherState?
    private var chainingKey: SymmetricKey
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
        chainingKey = SymmetricKey(data: initialHash)
    }

    mutating func mixKey(_ inputKeyMaterial: some ContiguousBytes) throws(NoiseError) {
        let derived = Self.hkdf2(chainingKey: chainingKey, inputKeyMaterial: inputKeyMaterial)
        chainingKey = derived.first
        cipherState = try CipherState(key: derived.second)
    }

    mutating func mixHash(_ bytes: some ContiguousBytes) {
        var hasher = SHA256()
        hasher.update(data: handshakeHash)
        bytes.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        handshakeHash = Data(hasher.finalize())
    }

    mutating func mixKeyAndHash(_ inputKeyMaterial: some ContiguousBytes) throws(NoiseError) {
        let derived = Self.hkdf3(chainingKey: chainingKey, inputKeyMaterial: inputKeyMaterial)
        chainingKey = derived.first
        mixHash(derived.second)
        cipherState = try CipherState(key: derived.third)
    }

    mutating func encryptAndHash(_ plaintext: Data) throws(NoiseError) -> Data {
        guard var cipher = cipherState else {
            throw .invalidHandshakeState
        }
        let ciphertext = try cipher.encryptWithAd(handshakeHash, plaintext: plaintext)
        cipherState = cipher
        mixHash(ciphertext)
        return ciphertext
    }

    mutating func decryptAndHash(_ ciphertext: Data) throws(NoiseError) -> Data {
        guard var cipher = cipherState else {
            throw .invalidHandshakeState
        }
        let plaintext = try cipher.decryptWithAd(handshakeHash, ciphertext: ciphertext)
        cipherState = cipher
        mixHash(ciphertext)
        return plaintext
    }

    struct DualWebSocketSubkeyMaterial: Sendable {
        let initiatorKey: SymmetricKey
        let responderKey: SymmetricKey
        let bindingToken: Data
    }

    func split() throws(NoiseError) -> (CipherState, CipherState) {
        let derived = Self.hkdf2(chainingKey: chainingKey, inputKeyMaterial: Data())
        return try (CipherState(key: derived.first), CipherState(key: derived.second))
    }

    func deriveDualWebSocketSubkeys(
        domain: Data = Data("vetro-dual-wss-media-v1".utf8)
    ) -> DualWebSocketSubkeyMaterial {
        let saltInput = handshakeHash + domain
        let extracted = SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: saltInput, using: chainingKey))
        let derived = Self.hkdf3(chainingKey: extracted, inputKeyMaterial: domain)
        return DualWebSocketSubkeyMaterial(
            initiatorKey: derived.first,
            responderKey: derived.second,
            bindingToken: derived.third.withUnsafeBytes { Data($0) }
        )
    }

    struct DerivedPair {
        let first: SymmetricKey
        let second: SymmetricKey
    }

    struct DerivedTriple {
        let first: SymmetricKey
        let second: SymmetricKey
        let third: SymmetricKey
    }

    static func hkdf2(chainingKey: SymmetricKey, inputKeyMaterial: some ContiguousBytes) -> DerivedPair {
        expand(chainingKey: chainingKey, inputKeyMaterial: inputKeyMaterial, outputCount: 2) { output in
            DerivedPair(first: output(0), second: output(1))
        }
    }

    static func hkdf3(chainingKey: SymmetricKey, inputKeyMaterial: some ContiguousBytes) -> DerivedTriple {
        expand(chainingKey: chainingKey, inputKeyMaterial: inputKeyMaterial, outputCount: 3) { output in
            DerivedTriple(first: output(0), second: output(1), third: output(2))
        }
    }

    private static func expand<Derived>(
        chainingKey: SymmetricKey,
        inputKeyMaterial: some ContiguousBytes,
        outputCount: Int,
        split: ((Int) -> SymmetricKey) -> Derived
    ) -> Derived {
        let pseudoRandomKey = inputKeyMaterial.withUnsafeBytes {
            HMAC<SHA256>.authenticationCode(for: $0, using: chainingKey)
        }
        let output = HKDF<SHA256>.expand(
            pseudoRandomKey: pseudoRandomKey,
            info: Data(),
            outputByteCount: outputCount * hashLength
        )
        return output.withUnsafeBytes { bytes in
            split { index in
                SymmetricKey(data: UnsafeRawBufferPointer(
                    rebasing: bytes[index * hashLength ..< (index + 1) * hashLength]
                ))
            }
        }
    }
}
