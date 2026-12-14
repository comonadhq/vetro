import CoreProtocol
import Foundation

struct HostRemoteUpdateFuzz {
    static let streamSalt: UInt64 = 0xB065_0187_2026_1214

    private static let mutationAlphabet: [UInt8] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 41, 42, 43, 44, 100, 101, 0xFF
    ]

    private static let versionAlphabet = Array("0123456789.beta-rc")

    private let seeds: [[UInt8]]

    init() throws {
        let current = try HostUpdateVersionInfo(version: "1.0.0", build: "10000999")
        let next = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let available = try HostUpdateAvailableInfo(
            available: next,
            releaseNotesSummary: "Signed update with fixes."
        )
        let encodedSeeds: [Data] = try [
            ControlMessage.checkHostUpdate.encode(),
            ControlMessage.installHostUpdate(expectedVersion: next.version, expectedBuild: next.build).encode(),
            ControlMessage.cancelHostUpdate.encode(),
            ControlMessage.revokeSession(reason: .hostUpdating).encode(),
            ControlMessage.hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .idle)).encode(),
            ControlMessage.hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .checking)).encode(),
            ControlMessage.hostUpdateStatus(HostUpdateStatusPayload(current: current, state: .upToDate)).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .available(available))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .downloading(progressPercent: 50))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .extracting(progressPercent: 80))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .readyToInstall(next))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .installing(next))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .relaunching(next))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .unavailable(.selfBuilt))
            ).encode(),
            ControlMessage.hostUpdateStatus(
                HostUpdateStatusPayload(current: current, state: .failed(.requiresAdminAuth))
            ).encode()
        ]
        seeds = encodedSeeds.map(Array.init)
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let currentVersion = rng.nextString(from: Self.versionAlphabet, maxLength: 16)
        let currentBuild = rng.nextString(from: Self.versionAlphabet, maxLength: 12)
        let targetVersion = rng.nextString(from: Self.versionAlphabet, maxLength: 16)
        let targetBuild = rng.nextString(from: Self.versionAlphabet, maxLength: 12)
        guard let current = try? HostUpdateVersionInfo(version: currentVersion, build: currentBuild),
              let target = try? HostUpdateVersionInfo(version: targetVersion, build: targetBuild)
        else {
            preconditionFailure("Valid HostUpdateVersionInfo failed to initialize.")
        }

        let install = ControlMessage.installHostUpdate(expectedVersion: target.version, expectedBuild: target.build)
        verifyRoundTrip(install)

        let state = makeRandomState(rng: &rng, target: target)
        if let payload = try? HostUpdateStatusPayload(current: current, state: state) {
            verifyRoundTrip(.hostUpdateStatus(payload))
        } else {
            preconditionFailure("Valid HostUpdateStatusPayload failed to initialize.")
        }
    }

    private func makeRandomState(rng: inout SplitMix64, target: HostUpdateVersionInfo) -> HostUpdateState {
        let reasons = HostUpdateFailureReason.allCases
        let reason = reasons[rng.nextIndex(below: reasons.count)]
        let percent = UInt8(rng.next() % 101)
        let states: [HostUpdateState] = [
            .idle,
            .checking,
            .upToDate,
            (try? HostUpdateAvailableInfo(
                available: target,
                releaseNotesSummary: "Notes \(rng.next() & 0xFFFF)"
            )).map(HostUpdateState.available) ?? .upToDate,
            .downloading(progressPercent: percent),
            .extracting(progressPercent: percent),
            .readyToInstall(target),
            .installing(target),
            .relaunching(target),
            .unavailable(reason),
            .failed(reason)
        ]
        return states[rng.nextIndex(below: states.count)]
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
        precondition(redecoded == decoded, "HostRemoteUpdate mutated ControlMessage round-trip failed.")
        return 1
    }

    private func verifyRoundTrip(_ message: ControlMessage) {
        if let encoded = try? message.encode(), let decoded = try? ControlMessage.decode(encoded) {
            precondition(decoded == message, "HostRemoteUpdate ControlMessage round-trip law failed.")
        } else {
            preconditionFailure("Valid HostRemoteUpdate ControlMessage failed to encode or decode.")
        }
    }
}
