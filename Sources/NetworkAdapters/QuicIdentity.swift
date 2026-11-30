import CommonCrypto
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
        let pkcs8Key = buildPKCS8PrivateKey(
            rawPrivateKey: signingKey.rawRepresentation,
            publicKeyBytes: publicKeyBytes
        )
        let password = UUID().uuidString
        let pfxData = try buildPKCS12Archive(
            certificateDER: certificateDER,
            pkcs8Key: pkcs8Key,
            publicKeyBytes: publicKeyBytes,
            password: password
        )
        let secIdentity = try importInMemoryIdentity(pfxData: pfxData, password: password)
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

    private static func buildPKCS8PrivateKey(rawPrivateKey: Data, publicKeyBytes: Data) -> Data {
        let ecPrivateKey = DER.sequence([
            DER.integer(1),
            DER.octetString(rawPrivateKey),
            DER.context(0, DER.oid(OID.prime256v1)),
            DER.context(1, DER.bitString(publicKeyBytes))
        ])
        return DER.sequence([
            DER.integer(0),
            DER.sequence([DER.oid(OID.ecPublicKey), DER.oid(OID.prime256v1)]),
            DER.octetString(ecPrivateKey)
        ])
    }

    private static func buildPKCS12Archive(
        certificateDER: Data,
        pkcs8Key: Data,
        publicKeyBytes: Data,
        password: String
    ) throws(NetworkAdapterError) -> Data {
        let encSalt = randomBytes(count: 16)
        let iv = randomBytes(count: 16)
        let iterations: UInt32 = 2048
        let encryptedKey = try encryptAES256CBC(
            plaintext: pkcs8Key,
            password: password,
            salt: encSalt,
            iv: iv,
            iterations: iterations
        )
        let pbes2Alg = DER.sequence([
            DER.oid(OID.pbes2),
            DER.sequence([
                DER.sequence([
                    DER.oid(OID.pbkdf2),
                    DER.sequence([
                        DER.octetString(encSalt),
                        DER.integer(Int(iterations)),
                        DER.sequence([DER.oid(OID.hmacWithSHA256), DER.null])
                    ])
                ]),
                DER.sequence([DER.oid(OID.aes256CBC), DER.octetString(iv)])
            ])
        ])
        let encryptedKeyInfo = DER.sequence([pbes2Alg, DER.octetString(encryptedKey)])
        let localKeyID = Data(SHA256.hash(data: publicKeyBytes).prefix(20))
        let attributes = DER.set([DER.sequence([DER.oid(OID.localKeyID), DER.set([DER.octetString(localKeyID)])])])

        let keyBag = DER.sequence([DER.oid(OID.shroudedKeyBag), DER.context(0, encryptedKeyInfo), attributes])
        let certBagValue = DER.sequence([DER.oid(OID.x509Certificate), DER.context(0, DER.octetString(certificateDER))])
        let certBag = DER.sequence([DER.oid(OID.certBag), DER.context(0, certBagValue), attributes])

        let safeContents = DER.sequence([certBag, keyBag])
        let contentInfo = DER.sequence([DER.oid(OID.pkcs7Data), DER.context(0, DER.octetString(safeContents))])
        let authSafeBytes = DER.sequence([contentInfo])

        let macSalt = randomBytes(count: 16)
        let macIterations = 2048
        let macKey = pkcs12DeriveMACKeySHA256(
            password: password,
            salt: macSalt,
            iterations: macIterations,
            length: 32
        )
        let macCode = Data(HMAC<SHA256>.authenticationCode(for: authSafeBytes, using: SymmetricKey(data: macKey)))
        let macData = DER.sequence([
            DER.sequence([DER.sequence([DER.oid(OID.sha256), DER.null]), DER.octetString(macCode)]),
            DER.octetString(macSalt),
            DER.integer(macIterations)
        ])

        return DER.sequence([
            DER.integer(3),
            DER.sequence([DER.oid(OID.pkcs7Data), DER.context(0, DER.octetString(authSafeBytes))]),
            macData
        ])
    }

    private static func importInMemoryIdentity(
        pfxData: Data,
        password: String
    ) throws(NetworkAdapterError) -> SecIdentity {
        var options: [String: Any] = [
            kSecImportExportPassphrase as String: password
        ]
        #if os(macOS)
            options[kSecImportToMemoryOnly as String] = kCFBooleanTrue
        #endif

        var rawItems: CFArray?
        let status = SecPKCS12Import(pfxData as CFData, options as CFDictionary, &rawItems)
        guard status == errSecSuccess,
              let itemsArray = rawItems,
              CFArrayGetCount(itemsArray) > 0,
              let firstEntryPtr = CFArrayGetValueAtIndex(itemsArray, 0)
        else {
            throw .identityGenerationFailed("SecPKCS12Import failed with status \(status)")
        }
        let firstEntry = Unmanaged<CFTypeRef>.fromOpaque(firstEntryPtr).takeUnretainedValue()
        guard CFGetTypeID(firstEntry) == CFDictionaryGetTypeID() else {
            throw .identityGenerationFailed("SecPKCS12Import returned unexpected entry type")
        }
        let dictionary = Unmanaged<CFDictionary>.fromOpaque(firstEntryPtr).takeUnretainedValue()
        let keyPtr = Unmanaged.passUnretained(kSecImportItemIdentity).toOpaque()
        guard let identityPtr = CFDictionaryGetValue(dictionary, keyPtr) else {
            throw .identityGenerationFailed("SecPKCS12Import returned no SecIdentity")
        }
        let identityRef = Unmanaged<CFTypeRef>.fromOpaque(identityPtr).takeUnretainedValue()
        guard CFGetTypeID(identityRef) == SecIdentityGetTypeID() else {
            throw .identityGenerationFailed("SecPKCS12Import identity value had wrong CFTypeID")
        }
        return Unmanaged<SecIdentity>.fromOpaque(identityPtr).takeUnretainedValue()
    }

    private static func encryptAES256CBC(
        plaintext: Data,
        password: String,
        salt: Data,
        iv: Data,
        iterations: UInt32
    ) throws(NetworkAdapterError) -> Data {
        var derivedKey = [UInt8](repeating: 0, count: 32)
        let kdfStatus = salt.withUnsafeBytes { saltPtr in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                password,
                password.utf8.count,
                saltPtr.bindMemory(to: UInt8.self).baseAddress,
                salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                iterations,
                &derivedKey,
                derivedKey.count
            )
        }
        guard kdfStatus == kCCSuccess else {
            throw .identityGenerationFailed("PBKDF2 failed with status \(kdfStatus)")
        }

        var outputBuffer = [UInt8](repeating: 0, count: plaintext.count + kCCBlockSizeAES128)
        var outputLength = 0
        let cryptStatus = iv.withUnsafeBytes { ivPtr in
            plaintext.withUnsafeBytes { inputPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionPKCS7Padding),
                    derivedKey,
                    derivedKey.count,
                    ivPtr.bindMemory(to: UInt8.self).baseAddress,
                    inputPtr.bindMemory(to: UInt8.self).baseAddress,
                    plaintext.count,
                    &outputBuffer,
                    outputBuffer.count,
                    &outputLength
                )
            }
        }
        guard cryptStatus == kCCSuccess else {
            throw .identityGenerationFailed("AES-256-CBC encryption failed with status \(cryptStatus)")
        }
        return Data(outputBuffer.prefix(outputLength))
    }

    /// RFC 7292 Appendix B.2 PKCS#12 KDF for SHA-256 integrity MAC (v=64, u=32, ID=3).
    private static func pkcs12DeriveMACKeySHA256(
        password: String,
        salt: Data,
        iterations: Int,
        length: Int
    ) -> Data {
        let blockSize = 64
        let hashLength = 32
        var bmpPassword = Data()
        for scalar in password.unicodeScalars {
            let codeUnit = UInt16(truncatingIfNeeded: scalar.value)
            bmpPassword.append(UInt8(codeUnit >> 8))
            bmpPassword.append(UInt8(codeUnit & 0xFF))
        }
        bmpPassword.append(contentsOf: [0x00, 0x00])

        let diversifier = Data(repeating: 0x03, count: blockSize)
        var inputBlocks = padBlocks(salt, blockSize: blockSize) + padBlocks(bmpPassword, blockSize: blockSize)
        let blockCount = (length + hashLength - 1) / hashLength
        var derived = Data()

        for _ in 0 ..< blockCount {
            var digest = Data(SHA256.hash(data: diversifier + inputBlocks))
            for _ in 1 ..< iterations {
                digest = Data(SHA256.hash(data: digest))
            }
            derived.append(digest)
            inputBlocks = advancePKCS12State(inputBlocks, with: digest, blockSize: blockSize)
        }
        return Data(derived.prefix(length))
    }

    private static func padBlocks(_ source: Data, blockSize: Int) -> Data {
        guard !source.isEmpty else {
            return Data()
        }
        let paddedCount = ((source.count + blockSize - 1) / blockSize) * blockSize
        var output = Data()
        output.reserveCapacity(paddedCount)
        for index in 0 ..< paddedCount {
            output.append(source[source.startIndex + (index % source.count)])
        }
        return output
    }

    private static func advancePKCS12State(_ state: Data, with digest: Data, blockSize: Int) -> Data {
        var expanded = [UInt8]()
        expanded.reserveCapacity(blockSize)
        for index in 0 ..< blockSize {
            expanded.append(digest[index % digest.count])
        }

        let blockCount = state.count / blockSize
        var nextState = Data()
        nextState.reserveCapacity(state.count)
        for blockIndex in 0 ..< blockCount {
            let start = blockIndex * blockSize
            var block = Array(state[start ..< (start + blockSize)])
            var carry: UInt16 = 1
            for byteIndex in stride(from: blockSize - 1, through: 0, by: -1) {
                let sum = UInt16(block[byteIndex]) + UInt16(expanded[byteIndex]) + carry
                block[byteIndex] = UInt8(sum & 0xFF)
                carry = sum >> 8
            }
            nextState.append(contentsOf: block)
        }
        return nextState
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status == errSecSuccess {
            return Data(bytes)
        }
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
    }
}

private enum OID {
    static let ecPublicKey: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
    static let prime256v1: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]
    static let ecdsaWithSHA256: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]
    static let commonName: [UInt8] = [0x55, 0x04, 0x03]
    static let pkcs7Data: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01]
    static let shroudedKeyBag: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x02]
    static let certBag: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x03]
    static let x509Certificate: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x16, 0x01]
    static let localKeyID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x15]
    static let pbes2: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0D]
    static let pbkdf2: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0C]
    static let hmacWithSHA256: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x09]
    static let aes256CBC: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x2A]
    static let sha256: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]
}

private enum DER {
    static let null = Data([0x05, 0x00])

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

    static func octetString(_ data: Data) -> Data {
        tlv(0x04, data)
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
