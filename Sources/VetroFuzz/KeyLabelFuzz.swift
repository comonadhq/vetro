import CoreProtocol
import Foundation

struct KeyLabelFuzz {
    static let streamSalt: UInt64 = 0xB020_0009_2027_0101

    private static let mutationAlphabet: [UInt8] = [0x00, 0x01, 0x04, 0x08, 0x09, 0x1F, 0x20, 0x24, 0x7F, 0xFF]

    func roundTripGenerated(rng: inout SplitMix64) {
        let event = event(rng: &rng)
        precondition(isStable(event), "A drawn key failed to round-trip.")
        let position = event.written(for: ProtocolFeatureSet.v1Baseline.subtracting(.keyLabels))
        precondition(position != event && isStable(position), "An older Mac got no position.")
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        guard let seed = try? event(rng: &rng).encode() else {
            preconditionFailure("A drawn key failed to encode.")
        }
        let mutated = Data(rng.mutate(Array(seed), alphabet: Self.mutationAlphabet))
        guard let event = try? InputEvent.decode(mutated), case let .key(scancode, _, _, .usLabel) = event else {
            return 0
        }
        precondition(USKeyLabel(scancode: scancode) != nil, "A key with no label was accepted.")
        precondition(isStable(event), "A mutated drawn key changed.")
        return 1
    }

    private func event(rng: inout SplitMix64) -> InputEvent {
        .key(
            scancode: USKeyLabel.scancodes[rng.nextIndex(below: USKeyLabel.scancodes.count)],
            isDown: rng.next() & 1 == 0,
            modifiers: KeyModifiers(rawValue: UInt8(rng.nextIndex(below: 32))),
            names: .usLabel
        )
    }

    private func isStable(_ event: InputEvent) -> Bool {
        guard let encoded = try? event.encode() else {
            return false
        }
        return (try? InputEvent.decode(encoded)) == event
    }
}
