import CoreProtocol
import Foundation

struct SignInRequestFuzz {
    static let streamSalt: UInt64 = 0x7369_676E_696E_3137
    private static let urlAlphabet = Array("https:/login.tailscale.com/a?#@%&=-_éXYZ019")
    private static let mutationAlphabet = Array("https:/login.tailscale.com/a?#@:%".utf8)

    private let seeds: [[UInt8]]

    init() throws(ProtocolError) {
        var seeds: [[UInt8]] = []
        for url in [
            "https://login.tailscale.com/a/1a2b3c4d5e6f",
            "https://login.tailscale.com/a/1a2b3c4d5e6f?next_url=https://evil.example",
            "https://login.tailscale.com.evil.example/a/1a2b3c4d5e6f"
        ] {
            try seeds.append(Array(ControlMessage.clientSignInRequest(url: url).encode()))
        }
        self.seeds = seeds
    }

    func roundTripGeneratedRequest(rng: inout SplitMix64) {
        let url = rng.nextString(from: Self.urlAlphabet, maxLength: ControlMessage.maxSignInURLBytes)
        let message = ControlMessage.clientSignInRequest(url: url)
        guard let encoded = try? message.encode() else {
            precondition(
                url.utf8.count > ControlMessage.maxSignInURLBytes,
                "A Client sign-in request within the byte limit failed to encode."
            )
            return
        }
        precondition(
            (try? ControlMessage.decode(encoded)) == message,
            "Client sign-in request round-trip law failed."
        )
    }

    func decodeMutatedSeed(rng: inout SplitMix64) -> Int {
        let seed = seeds[rng.nextIndex(below: seeds.count)]
        let bytes = rng.mutate(seed, alphabet: Self.mutationAlphabet)
        guard let message = try? ControlMessage.decode(Data(bytes)) else {
            return 0
        }
        let reencoded = try? message.encode()
        precondition(
            reencoded.flatMap { try? ControlMessage.decode($0) } == message,
            "Mutated Client sign-in request round-trip law failed."
        )
        return 1
    }
}
