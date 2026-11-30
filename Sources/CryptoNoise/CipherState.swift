import CryptoKit
import Foundation

public struct CipherState: Sendable {
    public static let tagByteCount = 16
    public static let keyByteCount = 32

    private var keyBytes: Data?
    private var nonceCounter: UInt64

    public init(keyBytes: Data? = nil) throws(NoiseError) {
        if let keyBytes {
            guard keyBytes.count == Self.keyByteCount else {
                throw .invalidKeyLength(expected: Self.keyByteCount, actual: keyBytes.count)
            }
        }
        self.keyBytes = keyBytes
        nonceCounter = 0
    }

    public var hasKey: Bool {
        keyBytes != nil
    }

    public var currentNonce: UInt64 {
        nonceCounter
    }

    public mutating func initializeKey(_ rawKey: Data?) throws(NoiseError) {
        if let rawKey {
            guard rawKey.count == Self.keyByteCount else {
                throw .invalidKeyLength(expected: Self.keyByteCount, actual: rawKey.count)
            }
        }
        keyBytes = rawKey
        nonceCounter = 0
    }

    public mutating func encryptWithAd(_ associatedData: Data, plaintext: Data) throws(NoiseError) -> Data {
        guard let keyBytes else {
            return plaintext
        }
        guard nonceCounter < UInt64.max else {
            throw .nonceExhausted
        }
        let sealed = try seal(keyBytes: keyBytes, nonceValue: nonceCounter, ad: associatedData, plaintext: plaintext)
        nonceCounter += 1
        return sealed
    }

    public mutating func decryptWithAd(_ associatedData: Data, ciphertext: Data) throws(NoiseError) -> Data {
        guard let keyBytes else {
            return ciphertext
        }
        guard nonceCounter < UInt64.max else {
            throw .nonceExhausted
        }
        guard ciphertext.count >= Self.tagByteCount else {
            throw .authenticationFailed
        }
        let plaintext = try open(
            keyBytes: keyBytes,
            nonceValue: nonceCounter,
            ad: associatedData,
            ciphertextAndTag: ciphertext
        )
        nonceCounter += 1
        return plaintext
    }

    public mutating func rekey() throws(NoiseError) {
        guard let keyBytes else {
            throw .invalidHandshakeState
        }
        // Noise spec section 4.2: REKEY(k) = ENCRYPT(k, 2^64-1, "", zeros_32)[0..<32].
        let zeros = Data(repeating: 0, count: Self.keyByteCount)
        let sealed = try seal(keyBytes: keyBytes, nonceValue: UInt64.max, ad: Data(), plaintext: zeros)
        self.keyBytes = Data(sealed.prefix(Self.keyByteCount))
    }

    private func seal(keyBytes: Data, nonceValue: UInt64, ad: Data, plaintext: Data) throws(NoiseError) -> Data {
        do {
            let key = SymmetricKey(data: keyBytes)
            let nonce = try makeNonce(nonceValue)
            let box = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce, authenticating: ad)
            var output = Data()
            output.reserveCapacity(box.ciphertext.count + box.tag.count)
            output.append(box.ciphertext)
            output.append(box.tag)
            return output
        } catch let error as NoiseError {
            throw error
        } catch {
            throw .authenticationFailed
        }
    }

    private func open(
        keyBytes: Data,
        nonceValue: UInt64,
        ad: Data,
        ciphertextAndTag: Data
    ) throws(NoiseError) -> Data {
        do {
            let key = SymmetricKey(data: keyBytes)
            let nonce = try makeNonce(nonceValue)
            let bodyEnd = ciphertextAndTag.count - Self.tagByteCount
            let body = ciphertextAndTag.prefix(bodyEnd)
            let tag = ciphertextAndTag.suffix(Self.tagByteCount)
            let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: body, tag: tag)
            return try ChaChaPoly.open(box, using: key, authenticating: ad)
        } catch let error as NoiseError {
            throw error
        } catch {
            throw .authenticationFailed
        }
    }

    private func makeNonce(_ value: UInt64) throws(NoiseError) -> ChaChaPoly.Nonce {
        // Noise spec section 4.2: 4 zero bytes followed by 64-bit little-endian nonce.
        var bytes = Data(repeating: 0, count: 12)
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { rawBuffer in
            bytes.replaceSubrange(4 ..< 12, with: rawBuffer)
        }
        do {
            return try ChaChaPoly.Nonce(data: bytes)
        } catch {
            throw .authenticationFailed
        }
    }
}
