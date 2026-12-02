import CryptoKit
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

public struct TransportSession: Sendable {
    public static let defaultMaxPayloadBytes = 4 * 1024 * 1024

    public let role: NoiseRole
    public let handshakeHash: Data
    public let remoteStaticPublicKey: NoisePublicKey
    public let maxPayloadBytes: Int

    private var sendCipher: CipherState
    private var receiveCipher: CipherState
    private let dualWebSocketSubkeys: SymmetricState.DualWebSocketSubkeyMaterial?

    public init(
        role: NoiseRole,
        sendCipher: CipherState,
        receiveCipher: CipherState,
        handshakeHash: Data,
        remoteStaticPublicKey: NoisePublicKey,
        maxPayloadBytes: Int = TransportSession.defaultMaxPayloadBytes
    ) {
        self.init(
            role: role,
            sendCipher: sendCipher,
            receiveCipher: receiveCipher,
            handshakeHash: handshakeHash,
            remoteStaticPublicKey: remoteStaticPublicKey,
            maxPayloadBytes: maxPayloadBytes,
            dualWebSocketSubkeys: nil
        )
    }

    init(
        role: NoiseRole,
        sendCipher: CipherState,
        receiveCipher: CipherState,
        handshakeHash: Data,
        remoteStaticPublicKey: NoisePublicKey,
        maxPayloadBytes: Int,
        dualWebSocketSubkeys: SymmetricState.DualWebSocketSubkeyMaterial?
    ) {
        self.role = role
        self.sendCipher = sendCipher
        self.receiveCipher = receiveCipher
        self.handshakeHash = handshakeHash
        self.remoteStaticPublicKey = remoteStaticPublicKey
        self.maxPayloadBytes = maxPayloadBytes
        self.dualWebSocketSubkeys = dualWebSocketSubkeys
    }

    public func deriveDualWebSocketMediaSubsession(
        maxPayloadBytes: Int? = nil
    ) throws(NoiseError) -> DualWebSocketSubsession {
        guard let subkeys = dualWebSocketSubkeys else {
            throw .invalidHandshakeState
        }
        let initiatorCipher = try CipherState(keyBytes: subkeys.initiatorKey)
        let responderCipher = try CipherState(keyBytes: subkeys.responderKey)
        let send: CipherState
        let receive: CipherState
        switch role {
        case .initiator:
            send = initiatorCipher
            receive = responderCipher
        case .responder:
            send = responderCipher
            receive = initiatorCipher
        }
        var bindIDInput = Data("vetro-dual-wss-bind-id-v1".utf8)
        bindIDInput.append(subkeys.bindingToken)
        let bindID = Data(SHA256.hash(data: bindIDInput).prefix(DualWebSocketSubsession.bindIDByteCount))
        let session = TransportSession(
            role: role,
            sendCipher: send,
            receiveCipher: receive,
            handshakeHash: handshakeHash,
            remoteStaticPublicKey: remoteStaticPublicKey,
            maxPayloadBytes: maxPayloadBytes ?? self.maxPayloadBytes,
            dualWebSocketSubkeys: nil
        )
        return DualWebSocketSubsession(
            mediaSession: session,
            bindingToken: subkeys.bindingToken,
            bindID: bindID
        )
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
