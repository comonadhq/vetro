import CoreProtocol
import Foundation

struct TouchMessageFuzz {
    static let streamSalt: UInt64 = 0xB020_0260_2026_1225

    private let seeds: [[UInt8]]

    init() throws {
        let question = try PointQuestion(number: 1, surfaceRevision: 3, normalizedX: 0.25, normalizedY: 0.75)
        let messages: [ControlMessage] = [
            .touch(.kindQuestion(question)),
            .touch(.kindAnswer(number: 1, .handle)),
            .touch(.newClick)
        ]
        seeds = try messages.map { try Array($0.encode()) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let number = UInt32(truncatingIfNeeded: rng.next()) | 1
        let kind = PointKind.allCases[rng.nextIndex(below: PointKind.allCases.count)]
        guard let question = try? PointQuestion(
            number: number,
            surfaceRevision: rng.next() | 1,
            normalizedX: Float(rng.nextIndex(below: 1001)) / 1000,
            normalizedY: Float(rng.nextIndex(below: 1001)) / 1000
        ) else {
            preconditionFailure("A valid point question failed.")
        }
        for message in [ControlMessage.touch(.kindQuestion(question)), .touch(.kindAnswer(number: number, kind))] {
            guard let encoded = try? message.encode(), let decoded = try? ControlMessage.decode(encoded) else {
                preconditionFailure("Touch ControlMessage failed round-trip.")
            }
            precondition(decoded == message, "Touch ControlMessage round-trip mismatch.")
        }
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        let seed = seeds[rng.nextIndex(below: seeds.count)]
        let mutated = Data(rng.mutate(seed, alphabet: [0x00, 0x01, 0x05, 0x06, 0x3F, 0x7F, 0x80, 0xA0, 0xA1, 0xFF]))
        guard let decoded = try? ControlMessage.decode(mutated) else {
            return 0
        }
        guard let encoded = try? decoded.encode(), let again = try? ControlMessage.decode(encoded) else {
            preconditionFailure("A decoded touch message failed to encode.")
        }
        precondition(again == decoded, "Touch ControlMessage mutated round-trip failed.")
        return 1
    }
}
