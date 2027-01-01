import CoreProtocol
import Foundation

struct WordLineFuzz {
    static let streamSalt: UInt64 = 0xB022_0C12_2026_1231

    private static let letters: [Character] = ["a", "é", " ", "語", "👩‍💻", ".", "\n"]

    private let phoneSeeds: [[UInt8]]
    private let macSeeds: [[UInt8]]

    init() throws {
        let phone: [PhoneWords] = try [
            .prepares, .listens, .hears(HeardWords(sentence: 7, text: "Open Notes", isFinal: true)), .closed(.stopped)
        ]
        let mac: [MacEar] = try [
            .state(MacEar.State(language: "en-US", sentence: 7, dropsBefore: 3, show: .listening)),
            .ended(.passwordField)
        ]
        phoneSeeds = try phone.map { try Array($0.encode()) }
        macSeeds = try mac.map { try Array($0.encode()) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let sentence = UInt32(truncatingIfNeeded: rng.next()) | 1
        let text = rng.nextString(from: Self.letters, maxLength: 900)
        guard let words = HeardWords(sentence: sentence, hearing: text, isFinal: rng.next() & 1 == 0) else {
            preconditionFailure("Clipped words failed.")
        }
        precondition(isStable(PhoneWords.hears(words)), "Phone words failed round-trip.")
        let show = MacEar.Show.allCases[rng.nextIndex(below: MacEar.Show.allCases.count)]
        guard let state = try? MacEar.State(
            language: "zh-Hans-CN", sentence: sentence, dropsBefore: sentence / 2 + 1, show: show
        ) else {
            preconditionFailure("A valid state failed.")
        }
        precondition(isStable(MacEar.state(state)), "Mac state failed round-trip.")
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        let alphabet: [UInt8] = [0x00, 0x01, 0x03, 0x04, 0x05, 0x0A, 0x7F, 0x81, 0x82, 0xFF]
        let phone = Data(rng.mutate(phoneSeeds[rng.nextIndex(below: phoneSeeds.count)], alphabet: alphabet))
        let mac = Data(rng.mutate(macSeeds[rng.nextIndex(below: macSeeds.count)], alphabet: alphabet))
        return accepts(PhoneWords.self, phone) + accepts(MacEar.self, mac)
    }

    private func accepts<Message: WordLineMessage>(_: Message.Type, _ bytes: Data) -> Int {
        guard let message = try? Message.decode(bytes) else {
            return 0
        }
        precondition(isStable(message), "A decoded word line message changed.")
        return 1
    }

    private func isStable<Message: WordLineMessage>(_ message: Message) -> Bool {
        guard let bytes = try? message.encode(), bytes.count <= WordLineLimits.maxMessageBytes else {
            return false
        }
        return (try? Message.decode(bytes)) == message
    }
}
