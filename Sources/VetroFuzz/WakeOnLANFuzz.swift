import CoreProtocol
import CryptoNoise
import Foundation

struct WakeOnLANFuzz {
    static let streamSalt: UInt64 = 0xB018_0103_2026_1220

    private static let mutationAlphabet: [UInt8] = [
        0x00, 0x01, 0x02, 0x04, 0x05, 0x2D, 0xAA, 0xBB, 0xFE, 0xFF
    ]

    private let seeds: [[UInt8]]

    init() throws {
        let first = try MACAddress(parsing: "aa:bb:cc:dd:ee:01")
        let second = try MACAddress(parsing: "02:11:22:33:44:55")
        let encodedSeeds: [Data] = try [
            ControlMessage.hostWakeInfo(HostWakeInfo(macAddresses: [first])).encode(),
            ControlMessage.hostWakeInfo(HostWakeInfo(macAddresses: [first, second])).encode()
        ]
        seeds = encodedSeeds.map(Array.init)
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let count = 1 + rng.nextIndex(below: HostWakeInfo.maxMACAddresses)
        var addresses: [MACAddress] = []
        var seen: Set<MACAddress> = []
        while addresses.count < count {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(MACAddress.byteCount)
            for index in 0 ..< MACAddress.byteCount {
                var octet = UInt8(truncatingIfNeeded: rng.next())
                if index == 0 {
                    octet &= 0xFE
                    if octet == 0 {
                        octet = 0x02
                    }
                }
                bytes.append(octet)
            }
            if let mac = try? MACAddress(bytes: Data(bytes)), seen.insert(mac).inserted {
                addresses.append(mac)
            }
        }
        guard let info = try? HostWakeInfo(macAddresses: addresses),
              let encoded = try? ControlMessage.hostWakeInfo(info).encode(),
              let decoded = try? ControlMessage.decode(encoded)
        else {
            preconditionFailure("Valid hostWakeInfo failed to round-trip.")
        }
        precondition(decoded == .hostWakeInfo(info), "hostWakeInfo round-trip mismatch.")

        for mac in addresses {
            let magic = WakeOnLANPacket.buildMagicPacket(for: mac)
            precondition(magic.count == WakeOnLANPacket.byteCount, "Magic packet length invariant failed.")
            precondition(WakeOnLANPacket.parseMagicPacket(magic) == mac, "Magic packet parse invariant failed.")
            guard let reparsed = try? MACAddress(parsing: mac.canonicalString), reparsed == mac else {
                preconditionFailure("Canonical MAC string failed to round-trip.")
            }
        }
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        let seed = seeds[rng.nextIndex(below: seeds.count)]
        let mutated = Data(rng.mutate(seed, alphabet: Self.mutationAlphabet))
        if let parsedPacket = WakeOnLANPacket.parseMagicPacket(mutated) {
            precondition(WakeOnLANPacket.buildMagicPacket(for: parsedPacket) == mutated)
        }
        guard let decoded = try? ControlMessage.decode(mutated),
              let reencoded = try? decoded.encode(),
              let redecoded = try? ControlMessage.decode(reencoded)
        else {
            return 0
        }
        precondition(redecoded == decoded, "WakeOnLAN mutated ControlMessage round-trip failed.")
        return 1
    }
}
