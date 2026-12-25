import CryptoKit
import Foundation
import Testing
@testable import CryptoNoise

@Suite("Key derivation and the end of a handshake")
struct KeyDerivationTests {
    struct KnownAnswers: Sendable {
        let pattern: NoisePattern
        let code: String
        let controlFromPhone: String
        let controlFromMac: String
        let controlAfterRekey: String
        let mediaFromPhone: String
        let mediaFromMac: String
        let bindingToken: String
        let bindID: String
    }

    static let knownAnswers = [
        KnownAnswers(
            pattern: .ik,
            code: "472384",
            controlFromPhone: "c0942fbd087cf2eaf766a60bc995b4d98396b893c1",
            controlFromMac: "a93a14be373bf909266e313ab82e93bfef9f4ad11a",
            controlAfterRekey: "4345d598ceed0673ea16b565ffe69e6b1f32ff9ce8",
            mediaFromPhone: "a5be67cffa1ebca17dce5cfe04a42d6269d273458e",
            mediaFromMac: "40b3a9731f2ae6a377d8c99c1d59468e0359574799",
            bindingToken: "dc4da9a19105fb8084cff5f34816af70f49c47296ca89f0dadfed20dd8a99a6c",
            bindID: "46206e55adf17af251c2f2d3bb169435"
        ),
        KnownAnswers(
            pattern: .ikPSK2,
            code: "987431",
            controlFromPhone: "e876d38c49d4235d8b11032391fc3fbef511f13b67",
            controlFromMac: "c1cf65d969fe3e5a58add580f34c2982cd3f26c070",
            controlAfterRekey: "b2639988cc9cb04b5e91000f093c07a0e5ff93303b",
            mediaFromPhone: "91dcbad4c4cd1ea3d80257684b32e8f891449f1270",
            mediaFromMac: "cadf2fb79b713695b556740c9677321198750ed728",
            bindingToken: "e9d3303690d09b95003b5f829bbbcca0374cae47376cbf56452e8a2ab17c7843",
            bindID: "e7a807ae8b3b84f31332636cfcdd5a51"
        )
    ]

    @Test("Each key of a connection keeps its value [control:key-derivation-known]", arguments: knownAnswers)
    func derivedKeysKeepTheirValue(_ known: KnownAnswers) throws {
        var (initiator, responder) = try FixedHandshake.completed(known.pattern)
        var phone = try initiator.finalizeDualWebSocket()
        var mac = try responder.finalizeDualWebSocket()
        let message = Data("vetro".utf8)

        #expect(phone.controlSession.shortAuthenticationString == known.code)
        #expect(try hex(phone.controlSession.encrypt(message)) == known.controlFromPhone)
        #expect(try hex(mac.controlSession.encrypt(message)) == known.controlFromMac)
        #expect(try hex(phone.mediaSubsession.mediaSession.encrypt(message)) == known.mediaFromPhone)
        #expect(try hex(mac.mediaSubsession.mediaSession.encrypt(message)) == known.mediaFromMac)
        #expect(hex(phone.mediaSubsession.bindingToken) == known.bindingToken)
        #expect(hex(phone.mediaSubsession.bindID) == known.bindID)
        try phone.controlSession.rekeySend()
        #expect(try hex(phone.controlSession.encrypt(message)) == known.controlAfterRekey)
    }

    @Test("A cipher needs a full key [control:cipher-needs-key]", arguments: [0, 16, 31, 33])
    func cipherNeedsAFullKey(byteCount: Int) {
        #expect(throws: NoiseError.invalidKeyLength(expected: 32, actual: byteCount)) {
            try CipherState(key: SymmetricKey(data: Data(repeating: 7, count: byteCount)))
        }
    }

    @Test("A saved private key loads as the same key")
    func savedPrivateKeyLoads() throws {
        let key = NoisePrivateKey()
        #expect(try NoisePrivateKey(rawBytes: key.rawRepresentation).publicKey == key.publicKey)
    }

    private func hex(_ data: Data) -> String {
        NoiseEncoding.encodeHex(data)
    }

    @Test(
        "A finished handshake keeps no secret [control:finished-handshake-forgets]",
        arguments: [NoisePattern.ik, .ikPSK2],
        [true, false]
    )
    func finalizedHandshakeKeepsNoSecret(_ pattern: NoisePattern, isDualWebSocket: Bool) throws {
        let (initiator, responder) = try FixedHandshake.completed(pattern)
        for var handshake in [initiator, responder] {
            #expect(!FixedHandshake.secrets(in: handshake).isEmpty)
            if isDualWebSocket {
                _ = try handshake.finalizeDualWebSocket()
            } else {
                _ = try handshake.finalize()
            }
            #expect(FixedHandshake.secrets(in: handshake).isEmpty)
        }
    }
}

private enum FixedHandshake {
    private static func bytes(_ byte: UInt8) -> Data {
        Data(repeating: byte, count: 32)
    }

    static func completed(_ pattern: NoisePattern) throws -> (HandshakeState, HandshakeState) {
        let preSharedKey = pattern.requiresPreSharedKey ? try NoisePreSharedKey(rawBytes: bytes(0x55)) : nil
        let mac = try NoisePrivateKey(rawBytes: bytes(0x22))
        var initiator = try HandshakeState(
            pattern: pattern,
            role: .initiator,
            localStatic: NoisePrivateKey(rawBytes: bytes(0x11)),
            remoteStatic: mac.publicKey,
            prologue: Data("known-answer".utf8),
            preSharedKey: preSharedKey,
            ephemeralKey: NoisePrivateKey(rawBytes: bytes(0x33))
        )
        var responder = try HandshakeState(
            pattern: pattern,
            role: .responder,
            localStatic: mac,
            prologue: Data("known-answer".utf8),
            preSharedKey: preSharedKey,
            ephemeralKey: NoisePrivateKey(rawBytes: bytes(0x44))
        )
        _ = try responder.readMessage(initiator.writeMessage())
        _ = try initiator.readMessage(responder.writeMessage())
        return (initiator, responder)
    }

    static func secrets(in value: Any) -> [String] {
        var found: [String] = []
        for child in Mirror(reflecting: value).children {
            let name = child.label ?? ""
            if child.value is NoisePrivateKey || child.value is NoisePreSharedKey || child.value is SymmetricState
                || child.value is CipherState || child.value is SymmetricKey {
                found.append(name)
            } else {
                found += secrets(in: child.value)
            }
        }
        return found
    }
}
