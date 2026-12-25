import CoreProtocol
import Foundation
import TransportCore

struct HostAddressFuzz {
    static let streamSalt: UInt64 = 0x0285_0096_2026_1225

    private static let mutationAlphabet: [UInt8] = Array("lants:/cfq.-@?0189".utf8) + [0x00, 0x01, 0x07, 0x60, 0xFF]
    private static let addresses = [
        "lan://192.168.1.20:47800", "lan://[fd00::1]:47800", "ts://studio.tail1234.ts.net",
        "cf://mac.example.com", "cfq://red-blue.trycloudflare.com"
    ]

    private let seeds: [[UInt8]]
    private let saved: SavedHostAddresses

    init() throws {
        let node = try HostTailscaleNode(stableNodeID: "nStudio", signerLoginName: "owner@example.com")
        let lists = try [
            HostAddressList(addresses: Self.addresses, pausedKinds: [], tailscaleNode: node),
            HostAddressList(addresses: [], pausedKinds: .all, tailscaleNode: nil)
        ]
        seeds = try lists.map { try Array(ControlMessage.hostAddresses($0).encode()) }
        saved = try SavedHostAddresses(routes: Self.addresses.map(TransportRoute.parse), tailscaleNode: node)
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let count = rng.nextIndex(below: Self.addresses.count + 1)
        let kinds = HostAddressKinds(rawValue: UInt8(rng.nextIndex(below: 8)))
        guard let list = try? HostAddressList(
                  addresses: Array(Self.addresses.prefix(count)),
                  pausedKinds: kinds,
                  tailscaleNode: nil
              ),
              let encoded = try? ControlMessage.hostAddresses(list).encode(),
              let decoded = try? ControlMessage.decode(encoded)
        else {
            preconditionFailure("Valid hostAddresses failed to round-trip.")
        }
        precondition(decoded == .hostAddresses(list), "hostAddresses round-trip mismatch.")
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        let mutated = Data(rng.mutate(seeds[rng.nextIndex(below: seeds.count)], alphabet: Self.mutationAlphabet))
        guard case let .hostAddresses(list) = try? ControlMessage.decode(mutated) else {
            return 0
        }
        let session = saved.routes[rng.nextIndex(below: saved.routes.count)]
        if let next = try? saved.updated(with: list, sessionRoute: session, typedRoute: nil) {
            precondition(next.routes.contains(session), "A list removed the address of the Session.")
            let again = try? next.updated(with: list, sessionRoute: session, typedRoute: nil)
            precondition(again == next, "The same list changed a record two times.")
            precondition(next.routes.count <= HostAddressList.maxAddresses, "A record got too many addresses.")
        }
        return 1
    }
}
