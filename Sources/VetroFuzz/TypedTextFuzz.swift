import CoreProtocol
import Foundation

struct TypedTextFuzz {
    static let streamSalt: UInt64 = 0xB020_0160_2026_1225

    private static let letters: [Character] = ["a", "é", "네", "🙂", "\n", "\t", " ", "\u{202F}"]
    private static let mutationAlphabet: [UInt8] = [0x00, 0x01, 0x04, 0x05, 0x08, 0x10, 0x7F, 0x80, 0xFF]

    private let seeds: [[UInt8]]

    init() throws {
        let events: [InputEvent] = [
            .typedText("one\ntwo"),
            .typedText("he ", deleting: 2),
            .typedText("", deleting: InputEvent.maxTypedDeletes)
        ]
        seeds = try events.map { try Array($0.encode()) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let count = UInt16(rng.nextIndex(below: Int(InputEvent.maxTypedDeletes) + 1))
        let hasText = count == 0 || rng.next() & 1 == 0
        let text = hasText ? rng.nextString(from: Self.letters, maxLength: 64) : ""
        let event = InputEvent.typedText(text, deleting: count)
        guard let encoded = try? event.encode(), let decoded = try? InputEvent.decode(encoded) else {
            preconditionFailure("Valid typedText failed to round-trip.")
        }
        precondition(decoded == event, "typedText round-trip mismatch.")
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        let seed = seeds[rng.nextIndex(below: seeds.count)]
        let mutated = Data(rng.mutate(seed, alphabet: Self.mutationAlphabet))
        guard case let .typedText(text, deleteCount) = try? InputEvent.decode(mutated) else {
            return 0
        }
        precondition(deleteCount <= InputEvent.maxTypedDeletes, "typedText passed its delete limit.")
        precondition(deleteCount > 0 || !text.isEmpty, "typedText with nothing to do was accepted.")
        let event = InputEvent.typedText(text, deleting: deleteCount)
        guard let encoded = try? event.encode(), let decoded = try? InputEvent.decode(encoded) else {
            preconditionFailure("Decoded typedText failed to round-trip.")
        }
        precondition(decoded == event, "Mutated typedText round-trip mismatch.")
        return 1
    }
}
