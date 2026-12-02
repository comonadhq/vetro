import Foundation
import Testing
@testable import CryptoNoise

@Suite("CryptoNoise Pairing, Session Security, and Invariants")
struct PairingAndSessionTests {
    @Test("PairingPayload URI encode/decode round-trip law", arguments: [
        ("Studio Mac", ["lan://192.168.1.20:7443"]),
        ("Mac Mini Headless", ["lan://10.0.0.5:7443", "ts://100.88.1.4:7443", "cf://mac.example.com"])
    ])
    func pairingPayloadRoundTrips(hostName: String, endpoints: [String]) throws {
        let hostKey = NoisePrivateKey()
        let psk = NoisePreSharedKey.generate()
        let payload = try PairingPayload(
            hostPublicKey: hostKey.publicKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: 2_000_000_000,
            endpoints: endpoints,
            hostName: hostName
        )

        let uri = payload.encodeURI()
        let decoded = try PairingPayload.decodeURI(uri, nowUnixSeconds: 1_999_999_000)
        #expect(decoded == payload)
    }

    @Test("Expired pairing URI is rejected")
    func expiredPairingURIFails() throws {
        let payload = try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 1000,
            endpoints: ["lan://192.168.1.20:7443"],
            hostName: "Office Mac"
        )
        let uri = payload.encodeURI()

        #expect(throws: NoiseError.pairingExpired) {
            try PairingPayload.decodeURI(uri, nowUnixSeconds: 1000)
        }
    }

    @Test(
        "Tampered or replayed packet fails auth without advancing nonce [control:noise-vectors-and-replay]"
    )
    func tamperAndReplayProtection() throws {
        let (initiator, responder) = try makeCompletedSessionPair(pattern: .ikPSK2)
        var sender = initiator
        var receiver = responder

        let original = Data("hello vetro".utf8)
        let wire = try sender.encrypt(original)

        var tampered = wire
        tampered[0] ^= 0xFF
        #expect(throws: NoiseError.authenticationFailed) {
            try receiver.decrypt(tampered)
        }
        #expect(receiver.receiveNonce == 0)

        let opened = try receiver.decrypt(wire)
        #expect(opened == original)
        #expect(receiver.receiveNonce == 1)

        #expect(throws: NoiseError.authenticationFailed) {
            try receiver.decrypt(wire)
        }
        #expect(receiver.receiveNonce == 1)
    }

    @Test("Rekeying rotates keys and preserves bidirectional decryption")
    func rekeyingRotatesKeys() throws {
        let (initiator, responder) = try makeCompletedSessionPair(pattern: .ik)
        var sender = initiator
        var receiver = responder

        try sender.rekeySend()
        let postRekeyCiphertext = try sender.encrypt(Data("after rekey".utf8))

        #expect(throws: NoiseError.authenticationFailed) {
            try receiver.decrypt(postRekeyCiphertext)
        }

        try receiver.rekeyReceive()
        #expect(try receiver.decrypt(postRekeyCiphertext) == Data("after rekey".utf8))
    }

    @Test("Wrong PSK fails handshake message 2 cleanly")
    func mismatchedPskRejectsHandshake() throws {
        let clientKey = NoisePrivateKey()
        let hostKey = NoisePrivateKey()
        var initiator = try HandshakeState(
            pattern: .ikPSK2,
            role: .initiator,
            localStatic: clientKey,
            remoteStatic: hostKey.publicKey,
            preSharedKey: NoisePreSharedKey.generate()
        )
        var responder = try HandshakeState(
            pattern: .ikPSK2,
            role: .responder,
            localStatic: hostKey,
            preSharedKey: NoisePreSharedKey.generate()
        )

        let msg1 = try initiator.writeMessage(payload: Data("pair".utf8))
        #expect(try responder.readMessage(msg1) == Data("pair".utf8))
        let msg2 = try responder.writeMessage(payload: Data("ok".utf8))

        #expect(throws: NoiseError.authenticationFailed) {
            try initiator.readMessage(msg2)
        }
    }

    @Test("All-zero low-order Curve25519 key is rejected during key agreement")
    func lowOrderPublicKeyRejected() throws {
        let privateKey = NoisePrivateKey()
        let lowOrderKey = try NoisePublicKey(rawBytes: Data(repeating: 0, count: 32))

        #expect(throws: NoiseError.keyAgreementFailed) {
            try privateKey.sharedSecret(with: lowOrderKey)
        }
    }

    @Test("Remote static allowlist authorization distinguishes paired and unknown peers")
    func remoteStaticAllowlistCheck() throws {
        let (_, hostSession) = try makeCompletedSessionPair(pattern: .ik)
        let unknownPeer = NoisePrivateKey().publicKey

        #expect(hostSession.isRemoteStaticAuthorized(in: [unknownPeer]) == false)
        #expect(hostSession.isRemoteStaticAuthorized(in: [unknownPeer, hostSession.remoteStaticPublicKey]) == true)
    }

    @Test("Dual-WSS HKDF media subsession derives matching independent keys once during handshake finalization")
    func dualWebSocketMediaSubsessionDerivation() throws {
        var (initiatorHS, responderHS) = try makeCompletedHandshakePair(pattern: .ikPSK2)
        let initiatorFinal = try initiatorHS.finalizeDualWebSocket()
        let responderFinal = try responderHS.finalizeDualWebSocket()
        var initiatorSub = initiatorFinal.mediaSubsession
        var responderSub = responderFinal.mediaSubsession

        #expect(throws: NoiseError.handshakeAlreadyComplete) {
            _ = try initiatorHS.finalizeDualWebSocket()
        }
        #expect(throws: NoiseError.handshakeAlreadyComplete) {
            _ = try responderHS.finalize()
        }

        #expect(initiatorSub.bindingToken.count == DualWebSocketSubsession.bindingTokenByteCount)
        #expect(initiatorSub.bindID.count == DualWebSocketSubsession.bindIDByteCount)
        #expect(initiatorSub.bindingToken == responderSub.bindingToken)
        #expect(initiatorSub.bindID == responderSub.bindID)
        #expect(initiatorSub.bindID != initiatorSub.bindingToken.prefix(DualWebSocketSubsession.bindIDByteCount))

        let videoBytes = Data("keyframe-bytes".utf8)
        let hostCiphertext = try responderSub.mediaSession.encrypt(videoBytes)
        #expect(try initiatorSub.mediaSession.decrypt(hostCiphertext) == videoBytes)

        var controlReceiver = initiatorFinal.controlSession
        #expect(throws: NoiseError.authenticationFailed) {
            try controlReceiver.decrypt(hostCiphertext)
        }

        let clientBindProof = try initiatorSub.mediaSession.encrypt(Data("bind-proof".utf8))
        #expect(try responderSub.mediaSession.decrypt(clientBindProof) == Data("bind-proof".utf8))

        var (otherInitiatorHS, _) = try makeCompletedHandshakePair(pattern: .ikPSK2)
        let otherSub = try otherInitiatorHS.finalizeDualWebSocket().mediaSubsession
        #expect(otherSub.bindingToken != initiatorSub.bindingToken)
        #expect(otherSub.bindID != initiatorSub.bindID)
    }

    private func makeCompletedSessionPair(pattern: NoisePattern) throws -> (TransportSession, TransportSession) {
        var (initiator, responder) = try makeCompletedHandshakePair(pattern: pattern)
        let sessions = try (initiator.finalize(), responder.finalize())
        #expect(throws: NoiseError.handshakeAlreadyComplete) {
            _ = try initiator.finalize()
        }
        return sessions
    }

    private func makeCompletedHandshakePair(pattern: NoisePattern) throws -> (HandshakeState, HandshakeState) {
        let clientStatic = NoisePrivateKey()
        let hostStatic = NoisePrivateKey()
        let psk: NoisePreSharedKey? = pattern.requiresPreSharedKey ? NoisePreSharedKey.generate() : nil

        var initiator = try HandshakeState(
            pattern: pattern,
            role: .initiator,
            localStatic: clientStatic,
            remoteStatic: hostStatic.publicKey,
            prologue: Data("vetro-v1".utf8),
            preSharedKey: psk
        )
        var responder = try HandshakeState(
            pattern: pattern,
            role: .responder,
            localStatic: hostStatic,
            prologue: Data("vetro-v1".utf8),
            preSharedKey: psk
        )

        let msg1 = try initiator.writeMessage()
        _ = try responder.readMessage(msg1)
        let msg2 = try responder.writeMessage()
        _ = try initiator.readMessage(msg2)
        return (initiator, responder)
    }
}
