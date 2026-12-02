import CryptoKit
import Foundation

public enum NoisePattern: String, Equatable, Sendable {
    case ik = "Noise_IK_25519_ChaChaPoly_SHA256"
    case ikPSK2 = "Noise_IKpsk2_25519_ChaChaPoly_SHA256"

    public var requiresPreSharedKey: Bool {
        switch self {
        case .ik:
            false
        case .ikPSK2:
            true
        }
    }
}

public enum NoiseRole: Equatable, Sendable {
    case initiator
    case responder
}

public struct HandshakeState: Sendable {
    public static let maxHandshakeMessageBytes = 65535

    private enum Step: Equatable, Sendable {
        case awaitingMessage1
        case awaitingMessage2
        case complete
        case finalized
    }

    public let pattern: NoisePattern
    public let role: NoiseRole

    private var symmetricState: SymmetricState
    private let localStatic: NoisePrivateKey
    private var localEphemeral: NoisePrivateKey?
    private let preselectedEphemeral: NoisePrivateKey?
    private var remoteStatic: NoisePublicKey?
    private var remoteEphemeral: NoisePublicKey?
    private let preSharedKey: NoisePreSharedKey?
    private var step: Step

    public init(
        pattern: NoisePattern,
        role: NoiseRole,
        localStatic: NoisePrivateKey,
        remoteStatic: NoisePublicKey? = nil,
        prologue: Data = Data(),
        preSharedKey: NoisePreSharedKey? = nil,
        ephemeralKey: NoisePrivateKey? = nil
    ) throws(NoiseError) {
        if pattern.requiresPreSharedKey, preSharedKey == nil {
            throw .missingPreSharedKey
        }
        if !pattern.requiresPreSharedKey, preSharedKey != nil {
            throw .unexpectedPreSharedKey
        }

        let responderStaticForPreMessage: NoisePublicKey
        switch role {
        case .initiator:
            guard let remoteStatic else {
                throw .missingRemoteStaticKey
            }
            responderStaticForPreMessage = remoteStatic
        case .responder:
            responderStaticForPreMessage = localStatic.publicKey
        }

        var state = SymmetricState(protocolName: pattern.rawValue)
        state.mixHash(prologue)
        state.mixHash(responderStaticForPreMessage.rawBytes)

        self.pattern = pattern
        self.role = role
        symmetricState = state
        self.localStatic = localStatic
        preselectedEphemeral = ephemeralKey
        self.remoteStatic = remoteStatic
        self.preSharedKey = preSharedKey
        step = .awaitingMessage1
    }

    public var isComplete: Bool {
        step == .complete
    }

    public var remoteStaticPublicKey: NoisePublicKey? {
        remoteStatic
    }

    public mutating func writeMessage(payload: Data = Data()) throws(NoiseError) -> Data {
        switch (role, step) {
        case (.initiator, .awaitingMessage1):
            try writeMessage1(payload: payload)
        case (.responder, .awaitingMessage2):
            try writeMessage2(payload: payload)
        case (_, .complete), (_, .finalized):
            throw .handshakeAlreadyComplete
        default:
            throw .invalidHandshakeState
        }
    }

    public mutating func readMessage(_ message: Data) throws(NoiseError) -> Data {
        guard message.count <= Self.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: Self.maxHandshakeMessageBytes, actual: message.count)
        }
        switch (role, step) {
        case (.responder, .awaitingMessage1):
            return try readMessage1(message)
        case (.initiator, .awaitingMessage2):
            return try readMessage2(message)
        case (_, .complete), (_, .finalized):
            throw .handshakeAlreadyComplete
        default:
            throw .invalidHandshakeState
        }
    }

    public mutating func finalize(
        maxPayloadBytes: Int = TransportSession.defaultMaxPayloadBytes
    ) throws(NoiseError) -> TransportSession {
        try consumeCompletedControlSession(maxPayloadBytes: maxPayloadBytes)
    }

    public mutating func finalizeDualWebSocket(
        maxPayloadBytes: Int = TransportSession.defaultMaxPayloadBytes
    ) throws(NoiseError) -> FinalizedDualWebSocketSession {
        let controlSession = try consumeCompletedControlSession(maxPayloadBytes: maxPayloadBytes)
        let subkeys = symmetricState.deriveDualWebSocketSubkeys()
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
        let mediaSession = TransportSession(
            role: role,
            sendCipher: send,
            receiveCipher: receive,
            handshakeHash: controlSession.handshakeHash,
            remoteStaticPublicKey: controlSession.remoteStaticPublicKey,
            maxPayloadBytes: maxPayloadBytes
        )
        let subsession = DualWebSocketSubsession(
            mediaSession: mediaSession,
            bindingToken: subkeys.bindingToken,
            bindID: bindID
        )
        return FinalizedDualWebSocketSession(controlSession: controlSession, mediaSubsession: subsession)
    }

    private mutating func consumeCompletedControlSession(
        maxPayloadBytes: Int
    ) throws(NoiseError) -> TransportSession {
        if step == .finalized {
            throw .handshakeAlreadyComplete
        }
        guard step == .complete else {
            throw .handshakeIncomplete
        }
        guard let remoteStatic else {
            throw .missingRemoteStaticKey
        }
        let (c1, c2) = try symmetricState.split()
        let sendCipher: CipherState
        let receiveCipher: CipherState
        switch role {
        case .initiator:
            sendCipher = c1
            receiveCipher = c2
        case .responder:
            sendCipher = c2
            receiveCipher = c1
        }
        step = .finalized
        return TransportSession(
            role: role,
            sendCipher: sendCipher,
            receiveCipher: receiveCipher,
            handshakeHash: symmetricState.handshakeHash,
            remoteStaticPublicKey: remoteStatic,
            maxPayloadBytes: maxPayloadBytes
        )
    }

    private mutating func writeMessage1(payload: Data) throws(NoiseError) -> Data {
        guard let rs = remoteStatic else {
            throw .missingRemoteStaticKey
        }
        let e = preselectedEphemeral ?? NoisePrivateKey()
        localEphemeral = e
        let ePublic = e.publicKey.rawBytes

        var buffer = Data()
        buffer.append(ePublic)
        symmetricState.mixHash(ePublic)
        if pattern.requiresPreSharedKey {
            try symmetricState.mixKey(ePublic)
        }

        let es = try e.sharedSecret(with: rs)
        try symmetricState.mixKey(es)

        let encryptedStatic = try symmetricState.encryptAndHash(localStatic.publicKey.rawBytes)
        buffer.append(encryptedStatic)

        let ss = try localStatic.sharedSecret(with: rs)
        try symmetricState.mixKey(ss)

        let encryptedPayload = try symmetricState.encryptAndHash(payload)
        buffer.append(encryptedPayload)

        guard buffer.count <= Self.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: Self.maxHandshakeMessageBytes, actual: buffer.count)
        }
        step = .awaitingMessage2
        return buffer
    }

    private mutating func readMessage1(_ message: Data) throws(NoiseError) -> Data {
        let encryptedStaticLength = NoisePublicKey.byteCount + CipherState.tagByteCount
        let minimumBytes = NoisePublicKey.byteCount + encryptedStaticLength + CipherState.tagByteCount
        guard message.count >= minimumBytes else {
            throw .messageTooShort(expectedAtLeast: minimumBytes, actual: message.count)
        }

        var workingState = symmetricState
        let reBytes = Data(message.prefix(NoisePublicKey.byteCount))
        let re = try NoisePublicKey(rawBytes: reBytes)
        workingState.mixHash(reBytes)
        if pattern.requiresPreSharedKey {
            try workingState.mixKey(reBytes)
        }

        let es = try localStatic.sharedSecret(with: re)
        try workingState.mixKey(es)

        let staticStart = NoisePublicKey.byteCount
        let staticEnd = staticStart + encryptedStaticLength
        let decryptedStaticBytes = try workingState.decryptAndHash(Data(message[staticStart ..< staticEnd]))
        let rs = try NoisePublicKey(rawBytes: decryptedStaticBytes)

        let ss = try localStatic.sharedSecret(with: rs)
        try workingState.mixKey(ss)

        let payload = try workingState.decryptAndHash(Data(message[staticEnd...]))

        symmetricState = workingState
        remoteEphemeral = re
        remoteStatic = rs
        step = .awaitingMessage2
        return payload
    }

    private mutating func writeMessage2(payload: Data) throws(NoiseError) -> Data {
        guard let re = remoteEphemeral, let rs = remoteStatic else {
            throw .invalidHandshakeState
        }
        let e = preselectedEphemeral ?? NoisePrivateKey()
        localEphemeral = e
        let ePublic = e.publicKey.rawBytes

        var buffer = Data()
        buffer.append(ePublic)
        symmetricState.mixHash(ePublic)
        if pattern.requiresPreSharedKey {
            try symmetricState.mixKey(ePublic)
        }

        let ee = try e.sharedSecret(with: re)
        try symmetricState.mixKey(ee)

        let se = try e.sharedSecret(with: rs)
        try symmetricState.mixKey(se)

        if let preSharedKey {
            try symmetricState.mixKeyAndHash(preSharedKey.rawBytes)
        }

        let encryptedPayload = try symmetricState.encryptAndHash(payload)
        buffer.append(encryptedPayload)

        guard buffer.count <= Self.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: Self.maxHandshakeMessageBytes, actual: buffer.count)
        }
        step = .complete
        return buffer
    }

    private mutating func readMessage2(_ message: Data) throws(NoiseError) -> Data {
        guard let e = localEphemeral else {
            throw .invalidHandshakeState
        }
        let minimumBytes = NoisePublicKey.byteCount + CipherState.tagByteCount
        guard message.count >= minimumBytes else {
            throw .messageTooShort(expectedAtLeast: minimumBytes, actual: message.count)
        }

        var workingState = symmetricState
        let reBytes = Data(message.prefix(NoisePublicKey.byteCount))
        let re = try NoisePublicKey(rawBytes: reBytes)
        workingState.mixHash(reBytes)
        if pattern.requiresPreSharedKey {
            try workingState.mixKey(reBytes)
        }

        let ee = try e.sharedSecret(with: re)
        try workingState.mixKey(ee)

        let se = try localStatic.sharedSecret(with: re)
        try workingState.mixKey(se)

        if let preSharedKey {
            try workingState.mixKeyAndHash(preSharedKey.rawBytes)
        }

        let payload = try workingState.decryptAndHash(Data(message[NoisePublicKey.byteCount...]))

        symmetricState = workingState
        remoteEphemeral = re
        step = .complete
        return payload
    }
}
