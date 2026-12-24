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

    private struct Secrets: Sendable {
        var symmetricState: SymmetricState
        let localStatic: NoisePrivateKey
        var localEphemeral: NoisePrivateKey?
        let preSharedKey: NoisePreSharedKey?
    }

    private enum Step: Sendable {
        case awaitingMessage1(Secrets)
        case awaitingMessage2(Secrets)
        case complete(Secrets)
        case finalized
    }

    public let pattern: NoisePattern
    public let role: NoiseRole

    private var remoteStatic: NoisePublicKey?
    private var remoteEphemeral: NoisePublicKey?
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
        self.remoteStatic = remoteStatic
        step = .awaitingMessage1(Secrets(
            symmetricState: state,
            localStatic: localStatic,
            localEphemeral: ephemeralKey,
            preSharedKey: preSharedKey
        ))
    }

    public var isComplete: Bool {
        guard case .complete = step else {
            return false
        }
        return true
    }

    public var remoteStaticPublicKey: NoisePublicKey? {
        remoteStatic
    }

    public mutating func writeMessage(payload: Data = Data()) throws(NoiseError) -> Data {
        switch (role, step) {
        case let (.initiator, .awaitingMessage1(secrets)):
            try writeMessage1(payload: payload, secrets: secrets)
        case let (.responder, .awaitingMessage2(secrets)):
            try writeMessage2(payload: payload, secrets: secrets)
        case (_, .complete), (_, .finalized):
            throw .handshakeAlreadyComplete
        case (.initiator, .awaitingMessage2), (.responder, .awaitingMessage1):
            throw .invalidHandshakeState
        }
    }

    public mutating func readMessage(_ message: Data) throws(NoiseError) -> Data {
        guard message.count <= Self.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: Self.maxHandshakeMessageBytes, actual: message.count)
        }
        switch (role, step) {
        case let (.responder, .awaitingMessage1(secrets)):
            return try readMessage1(message, secrets: secrets)
        case let (.initiator, .awaitingMessage2(secrets)):
            return try readMessage2(message, secrets: secrets)
        case (_, .complete), (_, .finalized):
            throw .handshakeAlreadyComplete
        case (.initiator, .awaitingMessage1), (.responder, .awaitingMessage2):
            throw .invalidHandshakeState
        }
    }

    public mutating func finalize(
        maxPayloadBytes: Int = TransportSession.defaultMaxPayloadBytes
    ) throws(NoiseError) -> TransportSession {
        let completed = try takeCompletedState()
        let (initiatorCipher, responderCipher) = try completed.symmetricState.split()
        return makeSession(
            initiatorCipher: initiatorCipher,
            responderCipher: responderCipher,
            completed: completed,
            maxPayloadBytes: maxPayloadBytes
        )
    }

    public mutating func finalizeDualWebSocket(
        maxPayloadBytes: Int = TransportSession.defaultMaxPayloadBytes
    ) throws(NoiseError) -> FinalizedDualWebSocketSession {
        let completed = try takeCompletedState()
        let (initiatorCipher, responderCipher) = try completed.symmetricState.split()
        let controlSession = makeSession(
            initiatorCipher: initiatorCipher,
            responderCipher: responderCipher,
            completed: completed,
            maxPayloadBytes: maxPayloadBytes
        )
        let subkeys = completed.symmetricState.deriveDualWebSocketSubkeys()
        let mediaSession = try makeSession(
            initiatorCipher: CipherState(key: subkeys.initiatorKey),
            responderCipher: CipherState(key: subkeys.responderKey),
            completed: completed,
            maxPayloadBytes: maxPayloadBytes
        )
        var bindIDInput = Data("vetro-dual-wss-bind-id-v1".utf8)
        bindIDInput.append(subkeys.bindingToken)
        let bindID = Data(SHA256.hash(data: bindIDInput).prefix(DualWebSocketSubsession.bindIDByteCount))
        let subsession = DualWebSocketSubsession(
            mediaSession: mediaSession,
            bindingToken: subkeys.bindingToken,
            bindID: bindID
        )
        return FinalizedDualWebSocketSession(controlSession: controlSession, mediaSubsession: subsession)
    }

    private struct CompletedState {
        let symmetricState: SymmetricState
        let remoteStatic: NoisePublicKey
    }

    private mutating func takeCompletedState() throws(NoiseError) -> CompletedState {
        switch step {
        case .awaitingMessage1, .awaitingMessage2:
            throw .handshakeIncomplete
        case .finalized:
            throw .handshakeAlreadyComplete
        case let .complete(secrets):
            guard let remoteStatic else {
                throw .missingRemoteStaticKey
            }
            step = .finalized
            return CompletedState(symmetricState: secrets.symmetricState, remoteStatic: remoteStatic)
        }
    }

    private func makeSession(
        initiatorCipher: CipherState,
        responderCipher: CipherState,
        completed: CompletedState,
        maxPayloadBytes: Int
    ) -> TransportSession {
        TransportSession(
            role: role,
            sendCipher: role == .initiator ? initiatorCipher : responderCipher,
            receiveCipher: role == .initiator ? responderCipher : initiatorCipher,
            handshakeHash: completed.symmetricState.handshakeHash,
            remoteStaticPublicKey: completed.remoteStatic,
            maxPayloadBytes: maxPayloadBytes
        )
    }

    private mutating func writeMessage1(payload: Data, secrets: Secrets) throws(NoiseError) -> Data {
        guard let rs = remoteStatic else {
            throw .missingRemoteStaticKey
        }
        var next = secrets
        let e = secrets.localEphemeral ?? NoisePrivateKey()
        next.localEphemeral = e
        let ePublic = e.publicKey.rawBytes

        var buffer = Data()
        buffer.append(ePublic)
        next.symmetricState.mixHash(ePublic)
        if pattern.requiresPreSharedKey {
            try next.symmetricState.mixKey(ePublic)
        }
        try next.symmetricState.mixKey(e.sharedSecret(with: rs))
        try buffer.append(next.symmetricState.encryptAndHash(secrets.localStatic.publicKey.rawBytes))
        try next.symmetricState.mixKey(secrets.localStatic.sharedSecret(with: rs))
        try buffer.append(next.symmetricState.encryptAndHash(payload))

        guard buffer.count <= Self.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: Self.maxHandshakeMessageBytes, actual: buffer.count)
        }
        step = .awaitingMessage2(next)
        return buffer
    }

    private mutating func readMessage1(_ message: Data, secrets: Secrets) throws(NoiseError) -> Data {
        let encryptedStaticLength = NoisePublicKey.byteCount + CipherState.tagByteCount
        let minimumBytes = NoisePublicKey.byteCount + encryptedStaticLength + CipherState.tagByteCount
        guard message.count >= minimumBytes else {
            throw .messageTooShort(expectedAtLeast: minimumBytes, actual: message.count)
        }

        var next = secrets
        let reBytes = Data(message.prefix(NoisePublicKey.byteCount))
        let re = try NoisePublicKey(rawBytes: reBytes)
        next.symmetricState.mixHash(reBytes)
        if pattern.requiresPreSharedKey {
            try next.symmetricState.mixKey(reBytes)
        }
        try next.symmetricState.mixKey(secrets.localStatic.sharedSecret(with: re))

        let staticStart = NoisePublicKey.byteCount
        let staticEnd = staticStart + encryptedStaticLength
        let rs = try NoisePublicKey(
            rawBytes: next.symmetricState.decryptAndHash(Data(message[staticStart ..< staticEnd]))
        )
        try next.symmetricState.mixKey(secrets.localStatic.sharedSecret(with: rs))
        let payload = try next.symmetricState.decryptAndHash(Data(message[staticEnd...]))

        remoteEphemeral = re
        remoteStatic = rs
        step = .awaitingMessage2(next)
        return payload
    }

    private mutating func writeMessage2(payload: Data, secrets: Secrets) throws(NoiseError) -> Data {
        guard let re = remoteEphemeral, let rs = remoteStatic else {
            throw .invalidHandshakeState
        }
        var next = secrets
        let e = secrets.localEphemeral ?? NoisePrivateKey()
        let ePublic = e.publicKey.rawBytes

        var buffer = Data()
        buffer.append(ePublic)
        next.symmetricState.mixHash(ePublic)
        if pattern.requiresPreSharedKey {
            try next.symmetricState.mixKey(ePublic)
        }
        try next.symmetricState.mixKey(e.sharedSecret(with: re))
        try next.symmetricState.mixKey(e.sharedSecret(with: rs))
        if let preSharedKey = secrets.preSharedKey {
            try next.symmetricState.mixKeyAndHash(preSharedKey.rawBytes)
        }
        try buffer.append(next.symmetricState.encryptAndHash(payload))

        guard buffer.count <= Self.maxHandshakeMessageBytes else {
            throw .messageTooLarge(maxBytes: Self.maxHandshakeMessageBytes, actual: buffer.count)
        }
        step = .complete(next)
        return buffer
    }

    private mutating func readMessage2(_ message: Data, secrets: Secrets) throws(NoiseError) -> Data {
        guard let e = secrets.localEphemeral else {
            throw .invalidHandshakeState
        }
        let minimumBytes = NoisePublicKey.byteCount + CipherState.tagByteCount
        guard message.count >= minimumBytes else {
            throw .messageTooShort(expectedAtLeast: minimumBytes, actual: message.count)
        }

        var next = secrets
        let reBytes = Data(message.prefix(NoisePublicKey.byteCount))
        let re = try NoisePublicKey(rawBytes: reBytes)
        next.symmetricState.mixHash(reBytes)
        if pattern.requiresPreSharedKey {
            try next.symmetricState.mixKey(reBytes)
        }
        try next.symmetricState.mixKey(e.sharedSecret(with: re))
        try next.symmetricState.mixKey(secrets.localStatic.sharedSecret(with: re))
        if let preSharedKey = secrets.preSharedKey {
            try next.symmetricState.mixKeyAndHash(preSharedKey.rawBytes)
        }
        let payload = try next.symmetricState.decryptAndHash(Data(message[NoisePublicKey.byteCount...]))

        remoteEphemeral = re
        step = .complete(next)
        return payload
    }
}
