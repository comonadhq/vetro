import Foundation
import Testing
@testable import CryptoNoise

private struct VectorBundle: Decodable {
    let vectors: [NoiseVector]
}

private struct NoiseVector: Decodable {
    struct Message: Decodable {
        let payload: String
        let ciphertext: String
    }

    let protocolName: String
    let initPrologue: String
    let initPsks: [String]?
    let initStatic: String
    let initEphemeral: String
    let initRemoteStatic: String
    let respPrologue: String
    let respPsks: [String]?
    let respStatic: String
    let respEphemeral: String
    let handshakeHash: String
    let messages: [Message]

    enum CodingKeys: String, CodingKey {
        case protocolName = "protocol_name"
        case initPrologue = "init_prologue"
        case initPsks = "init_psks"
        case initStatic = "init_static"
        case initEphemeral = "init_ephemeral"
        case initRemoteStatic = "init_remote_static"
        case respPrologue = "resp_prologue"
        case respPsks = "resp_psks"
        case respStatic = "resp_static"
        case respEphemeral = "resp_ephemeral"
        case handshakeHash = "handshake_hash"
        case messages
    }
}

@Suite("Official Cacophony/Snow Noise Test Vectors")
struct OfficialVectorsTests {
    @Test("Noise_IK and Noise_IKpsk2 match official ciphertexts and handshake hashes byte-for-byte")
    func officialVectorsMatchByteForByte() throws {
        let resourceURL = try #require(
            Bundle.module.url(forResource: "cacophony-ik-vectors", withExtension: "json")
        )
        let bundle = try JSONDecoder().decode(VectorBundle.self, from: Data(contentsOf: resourceURL))
        #expect(bundle.vectors.count == 2)

        for vector in bundle.vectors {
            try verify(vector)
        }
    }

    private func verify(_ vector: NoiseVector) throws {
        let pattern = try #require(NoisePattern(rawValue: vector.protocolName))
        let initPsk = try vector.initPsks?.first.map(NoisePreSharedKey.init(hexString:))
        let respPsk = try vector.respPsks?.first.map(NoisePreSharedKey.init(hexString:))

        var initiator = try HandshakeState(
            pattern: pattern,
            role: .initiator,
            localStatic: NoisePrivateKey(hexString: vector.initStatic),
            remoteStatic: NoisePublicKey(hexString: vector.initRemoteStatic),
            prologue: NoiseEncoding.decodeHex(vector.initPrologue),
            preSharedKey: initPsk,
            ephemeralKey: NoisePrivateKey(hexString: vector.initEphemeral)
        )

        var responder = try HandshakeState(
            pattern: pattern,
            role: .responder,
            localStatic: NoisePrivateKey(hexString: vector.respStatic),
            prologue: NoiseEncoding.decodeHex(vector.respPrologue),
            preSharedKey: respPsk,
            ephemeralKey: NoisePrivateKey(hexString: vector.respEphemeral)
        )

        let msg1Payload = try NoiseEncoding.decodeHex(vector.messages[0].payload)
        let msg1Ciphertext = try initiator.writeMessage(payload: msg1Payload)
        #expect(NoiseEncoding.encodeHex(msg1Ciphertext) == vector.messages[0].ciphertext)
        let decryptedMsg1 = try responder.readMessage(msg1Ciphertext)
        #expect(decryptedMsg1 == msg1Payload)

        let msg2Payload = try NoiseEncoding.decodeHex(vector.messages[1].payload)
        let msg2Ciphertext = try responder.writeMessage(payload: msg2Payload)
        #expect(NoiseEncoding.encodeHex(msg2Ciphertext) == vector.messages[1].ciphertext)
        let decryptedMsg2 = try initiator.readMessage(msg2Ciphertext)
        #expect(decryptedMsg2 == msg2Payload)

        var initSession = try initiator.finalize()
        var respSession = try responder.finalize()

        #expect(NoiseEncoding.encodeHex(initSession.handshakeHash) == vector.handshakeHash)
        #expect(NoiseEncoding.encodeHex(respSession.handshakeHash) == vector.handshakeHash)
        #expect(initSession.shortAuthenticationString == respSession.shortAuthenticationString)
        #expect(initSession.shortAuthenticationString.count == 6)

        for index in 2 ..< vector.messages.count {
            let payload = try NoiseEncoding.decodeHex(vector.messages[index].payload)
            if index.isMultiple(of: 2) {
                let encrypted = try initSession.encrypt(payload)
                #expect(NoiseEncoding.encodeHex(encrypted) == vector.messages[index].ciphertext)
                #expect(try respSession.decrypt(encrypted) == payload)
            } else {
                let encrypted = try respSession.encrypt(payload)
                #expect(NoiseEncoding.encodeHex(encrypted) == vector.messages[index].ciphertext)
                #expect(try initSession.decrypt(encrypted) == payload)
            }
        }
    }
}
