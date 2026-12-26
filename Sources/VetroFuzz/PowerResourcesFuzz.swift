import CoreProtocol
import Foundation

struct PowerResourcesFuzz {
    static let streamSalt: UInt64 = 0xB145_0001_2026_1208

    private static let mutationAlphabet: [UInt8] = [
        0, 1, 2, 3, 4, 5, 6, 10, 28, 29, 30, 31, 32, 100, 101, 0xFF
    ]

    private let seeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID()
        let laptopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 425,
            memoryUsedBytes: 12_000_000_000,
            memoryAvailableBytes: 20_000_000_000,
            memoryTotalBytes: 32_000_000_000,
            diskAvailableBytes: 250_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            uptimeSeconds: 86400,
            battery: HostBatteryState(percent: 82, isCharging: true)
        )
        let desktopSnapshot = try HostResourceSnapshot(
            cpuUsagePermille: 120,
            memoryUsedBytes: 8_000_000_000,
            memoryAvailableBytes: 24_000_000_000,
            memoryTotalBytes: 32_000_000_000,
            diskAvailableBytes: 500_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            uptimeSeconds: 3600,
            battery: nil
        )
        let encodedSeeds: [Data] = try [
            ControlMessage.revokeSession(reason: .peerRevoked).encode(),
            ControlMessage.revokeSession(reason: .hostSleeping).encode(),
            ControlMessage.lockMac(requestID: requestID).encode(),
            ControlMessage.sleepMac(requestID: requestID).encode(),
            ControlMessage.powerActionResult(PowerActionResult(
                requestID: requestID,
                action: .lock,
                status: .done
            )).encode(),
            ControlMessage.powerActionResult(PowerActionResult(
                requestID: requestID,
                action: .sleep,
                status: .refusedViewOnly
            )).encode(),
            ControlMessage.setResourceWatch(enabled: true).encode(),
            ControlMessage.setResourceWatch(enabled: false).encode(),
            ControlMessage.resourceSnapshot(laptopSnapshot).encode(),
            ControlMessage.resourceSnapshot(desktopSnapshot).encode(),
            ControlMessage.hostStatus(.ask(requestID: requestID)).encode(),
            ControlMessage.hostStatus(.reading(requestID: requestID, laptopSnapshot)).encode(),
            ControlMessage.hostStatus(.notReady(requestID: requestID)).encode()
        ]
        seeds = encodedSeeds.map(Array.init)
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let reasons = RevokeSessionReason.allCases
        let reason = reasons[rng.nextIndex(below: reasons.count)]
        let revoke = ControlMessage.revokeSession(reason: reason)
        if let encoded = try? revoke.encode(), let decoded = try? ControlMessage.decode(encoded) {
            precondition(decoded == revoke, "revokeSession round-trip law failed.")
        } else {
            preconditionFailure("Valid revokeSession failed to encode/decode.")
        }

        let cpu = UInt16(rng.next() % 1001)
        let memTotal = max(1, rng.next() % 1_000_000_000_000)
        let memUsed = rng.next() % (memTotal + 1)
        let memAvail = rng.next() % (memTotal + 1)
        let diskTotal = max(1, rng.next() % 4_000_000_000_000)
        let diskAvail = rng.next() % (diskTotal + 1)
        let battery: HostBatteryState? = rng.next() & 1 == 0
            ? try? HostBatteryState(percent: UInt8(rng.next() % 101), isCharging: rng.next() & 1 == 0)
            : nil
        if let snapshot = try? HostResourceSnapshot(
            cpuUsagePermille: cpu,
            memoryUsedBytes: memUsed,
            memoryAvailableBytes: memAvail,
            memoryTotalBytes: memTotal,
            diskAvailableBytes: diskAvail,
            diskTotalBytes: diskTotal,
            uptimeSeconds: rng.next(),
            battery: battery
        ) {
            let message = ControlMessage.resourceSnapshot(snapshot)
            if let encoded = try? message.encode(), let decoded = try? ControlMessage.decode(encoded) {
                precondition(decoded == message, "resourceSnapshot round-trip law failed.")
            } else {
                preconditionFailure("Valid resourceSnapshot failed to encode/decode.")
            }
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
        precondition(redecoded == decoded, "PowerResources mutated ControlMessage round-trip failed.")
        return 1
    }
}
