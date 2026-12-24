import CryptoKit
import Foundation

public struct CipherState: Sendable {
    public static let tagByteCount = 16
    static let keyByteCount = 32

    private var key: SymmetricKey
    private(set) var currentNonce: UInt64 = 0

    init(key: SymmetricKey) throws(NoiseError) {
        let byteCount = key.bitCount / 8
        guard byteCount == Self.keyByteCount else {
            throw .invalidKeyLength(expected: Self.keyByteCount, actual: byteCount)
        }
        self.key = key
    }

    mutating func encryptWithAd(_ associatedData: Data, plaintext: Data) throws(NoiseError) -> Data {
        guard currentNonce < UInt64.max else {
            throw .nonceExhausted
        }
        let sealed = try seal(nonceValue: currentNonce, ad: associatedData, plaintext: plaintext)
        currentNonce += 1
        return sealed
    }

    mutating func decryptWithAd(_ associatedData: Data, ciphertext: Data) throws(NoiseError) -> Data {
        guard currentNonce < UInt64.max else {
            throw .nonceExhausted
        }
        guard ciphertext.count >= Self.tagByteCount else {
            throw .authenticationFailed
        }
        let plaintext = try open(nonceValue: currentNonce, ad: associatedData, ciphertextAndTag: ciphertext)
        currentNonce += 1
        return plaintext
    }

    mutating func rekey() throws(NoiseError) {
        // Noise spec section 4.2: REKEY(k) = ENCRYPT(k, 2^64-1, "", zeros_32)[0..<32].
        let zeros = Data(repeating: 0, count: Self.keyByteCount)
        let sealed = try seal(nonceValue: UInt64.max, ad: Data(), plaintext: zeros)
        key = SymmetricKey(data: sealed.prefix(Self.keyByteCount))
    }

    private func seal(nonceValue: UInt64, ad: Data, plaintext: Data) throws(NoiseError) -> Data {
        do {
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

    private func open(nonceValue: UInt64, ad: Data, ciphertextAndTag: Data) throws(NoiseError) -> Data {
        do {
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
