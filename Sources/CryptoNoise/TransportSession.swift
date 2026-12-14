import Foundation

public struct DualWebSocketSubsession: Sendable {
    public static let bindIDByteCount = 16
    public static let bindingTokenByteCount = 32

    public var mediaSession: TransportSession
    public let bindingToken: Data
    public let bindID: Data

    public init(mediaSession: TransportSession, bindingToken: Data, bindID: Data) {
        self.mediaSession = mediaSession
        self.bindingToken = bindingToken
        self.bindID = bindID
    }
}

public struct FinalizedDualWebSocketSession: Sendable {
    public var controlSession: TransportSession
    public var mediaSubsession: DualWebSocketSubsession

    public init(controlSession: TransportSession, mediaSubsession: DualWebSocketSubsession) {
        self.controlSession = controlSession
        self.mediaSubsession = mediaSubsession
    }
}

public struct TransportSession: Sendable {
    public static let defaultMaxPayloadBytes = 4 * 1024 * 1024

    public let role: NoiseRole
    public let handshakeHash: Data
    public let remoteStaticPublicKey: NoisePublicKey
    public let maxPayloadBytes: Int

    private var sendCipher: CipherState
    private var receiveCipher: CipherState

    public init(
        role: NoiseRole,
        sendCipher: CipherState,
        receiveCipher: CipherState,
        handshakeHash: Data,
        remoteStaticPublicKey: NoisePublicKey,
        maxPayloadBytes: Int = TransportSession.defaultMaxPayloadBytes
    ) {
        self.role = role
        self.sendCipher = sendCipher
        self.receiveCipher = receiveCipher
        self.handshakeHash = handshakeHash
        self.remoteStaticPublicKey = remoteStaticPublicKey
        self.maxPayloadBytes = maxPayloadBytes
    }

    public var sendNonce: UInt64 {
        sendCipher.currentNonce
    }

    public var receiveNonce: UInt64 {
        receiveCipher.currentNonce
    }

    /// 6-digit Short Authentication String derived deterministically from the Noise handshake hash.
    public var shortAuthenticationString: String {
        let domain = Data("vetro-sas-v1".utf8)
        let derived = SymmetricState.hkdf2(chainingKey: handshakeHash, inputKeyMaterial: domain).0
        let rawValue: UInt32 = (UInt32(derived[0]) << 24)
            | (UInt32(derived[1]) << 16)
            | (UInt32(derived[2]) << 8)
            | UInt32(derived[3])
        let code = rawValue % 1_000_000
        let digits = String(code)
        if digits.count < 6 {
            return String(repeating: "0", count: 6 - digits.count) + digits
        }
        return digits
    }

    public func isRemoteStaticAuthorized(in allowlist: [NoisePublicKey]) -> Bool {
        var matched = false
        for candidate in allowlist where candidate == remoteStaticPublicKey {
            matched = true
        }
        return matched
    }

    public mutating func encrypt(_ plaintext: Data, associatedData: Data = Data()) throws(NoiseError) -> Data {
        guard plaintext.count <= maxPayloadBytes else {
            throw .messageTooLarge(maxBytes: maxPayloadBytes, actual: plaintext.count)
        }
        return try sendCipher.encryptWithAd(associatedData, plaintext: plaintext)
    }

    public mutating func adoptSendCipher(from other: TransportSession) {
        sendCipher = other.sendCipher
    }

    public mutating func decrypt(_ ciphertext: Data, associatedData: Data = Data()) throws(NoiseError) -> Data {
        let maxCiphertextBytes = maxPayloadBytes + CipherState.tagByteCount
        guard ciphertext.count <= maxCiphertextBytes else {
            throw .messageTooLarge(maxBytes: maxCiphertextBytes, actual: ciphertext.count)
        }
        return try receiveCipher.decryptWithAd(associatedData, ciphertext: ciphertext)
    }

    public mutating func rekeySend() throws(NoiseError) {
        try sendCipher.rekey()
    }

    public mutating func rekeyReceive() throws(NoiseError) {
        try receiveCipher.rekey()
    }
}
