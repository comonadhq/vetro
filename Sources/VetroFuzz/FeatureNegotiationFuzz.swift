import CoreProtocol
import Foundation

struct FeatureNegotiationFuzz {
    static let streamSalt: UInt64 = 0xB065_0001_2026_1210

    private static let mutationAlphabet: [UInt8] = [
        0, 1, 2, 10, 11, 12, 0x7F, 0x80, 0xFF
    ]

    private let seeds: [[UInt8]]

    init() throws {
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 2560, height: 1440, scaleFactor: 2)
        let futureMask = ProtocolFeatureSet(rawValue: ProtocolFeatureSet.v1Baseline.rawValue | (UInt64(1) << 42))
        let encodedSeeds: [Data] = try [
            ControlMessage.hello(
                HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: .v1Baseline)
            ).encode(),
            ControlMessage.hello(
                HelloPayload(deviceName: "iPad", supportsHEVC: false, features: futureMask)
            ).encode(),
            ControlMessage.welcome(
                WelcomePayload(hostName: "Studio Mac", displays: [display], inputEnabled: true, features: .v1Baseline)
            ).encode(),
            ControlMessage.welcome(
                WelcomePayload(hostName: "Mac", displays: [], inputEnabled: false, features: futureMask)
            ).encode()
        ]
        seeds = encodedSeeds.map(Array.init)
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let localFeatures = ProtocolFeatureSet(rawValue: rng.next())
        let remoteFeatures = ProtocolFeatureSet(rawValue: rng.next())
        let negotiatedA = ProtocolFeatureSet.negotiateFeatures(localFeatures, remoteFeatures)
        let negotiatedB = ProtocolFeatureSet.negotiateFeatures(remoteFeatures, localFeatures)
        precondition(negotiatedA == negotiatedB, "negotiateFeatures commutativity law failed.")
        precondition(
            negotiatedA.isSubset(of: localFeatures) && negotiatedA.isSubset(of: remoteFeatures),
            "negotiateFeatures subset law failed."
        )

        let hello = ControlMessage.hello(
            HelloPayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                deviceName: "Dev-\(rng.next() & 0xFFFF)",
                supportsHEVC: rng.next() & 1 == 0,
                features: localFeatures
            )
        )
        if let encoded = try? hello.encode(), let decoded = try? ControlMessage.decode(encoded) {
            precondition(decoded == hello, "v11 hello round-trip law failed.")
        } else {
            preconditionFailure("Valid v11 hello failed to encode or decode.")
        }

        let welcome = ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "Mac-\(rng.next() & 0xFFFF)",
                displays: [],
                inputEnabled: rng.next() & 1 == 0,
                features: remoteFeatures
            )
        )
        if let encoded = try? welcome.encode(), let decoded = try? ControlMessage.decode(encoded) {
            precondition(decoded == welcome, "v11 welcome round-trip law failed.")
        } else {
            preconditionFailure("Valid v11 welcome failed to encode or decode.")
        }
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        let seed = seeds[rng.nextIndex(below: seeds.count)]
        let mutated = Data(rng.mutate(seed, alphabet: Self.mutationAlphabet))
        guard let decoded = try? ControlMessage.decode(mutated),
              let reencoded = try? decoded.encode(),
              let redecoded = try? ControlMessage.decode(reencoded)
        else {
            return 0
        }
        precondition(redecoded == decoded, "FeatureNegotiation mutated ControlMessage round-trip failed.")
        return 1
    }
}
