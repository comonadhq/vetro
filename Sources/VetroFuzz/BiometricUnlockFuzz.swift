import CoreProtocol
import Foundation

struct BiometricUnlockFuzz {
    static let streamSalt: UInt64 = 0xB018_0463_2026_1220

    private static let mutationAlphabet: [UInt8] = [
        0x00, 0x01, 0x02, 0x04, 0x05, 0x0A, 0x0B, 0x2E, 0x2F, 0x30, 0x31, 0x32, 0xFF
    ]

    private let seeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let challengeID = UUID(uuidString: "66666666-7777-4888-9999-aaaaaaaaaaaa") ?? UUID()
        let nonce = Data(repeating: 0x5A, count: UnlockChallengePayload.nonceByteCount)
        let encodedSeeds: [Data] = try [
            ControlMessage.hostLockState(
                HostLockStatePayload(
                    isScreenLocked: true,
                    isRemoteUnlockEnabled: true,
                    isRemoteUnlockConfigured: true
                )
            ).encode(),
            ControlMessage.requestUnlockChallenge(requestID: requestID).encode(),
            ControlMessage.unlockChallenge(
                UnlockChallengePayload(
                    requestID: requestID,
                    challengeID: challengeID,
                    nonce: nonce,
                    expiresAtUnixSeconds: 1_800_000_030
                )
            ).encode(),
            ControlMessage.submitUnlockApproval(
                UnlockApprovalPayload(
                    requestID: requestID,
                    challengeID: challengeID,
                    nonce: nonce,
                    biometricOutcome: .authenticated
                )
            ).encode(),
            ControlMessage.unlockResult(
                UnlockResultPayload(requestID: requestID, status: .unlocked)
            ).encode(),
            ControlMessage.inputBlock(.passwordField).encode()
        ]
        seeds = encodedSeeds.map(Array.init)
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let requestID = UUID()
        let challengeID = UUID()
        var nonceBytes = [UInt8]()
        nonceBytes.reserveCapacity(UnlockChallengePayload.nonceByteCount)
        for _ in 0 ..< 4 {
            var word = rng.next()
            for _ in 0 ..< 8 {
                nonceBytes.append(UInt8(truncatingIfNeeded: word))
                word >>= 8
            }
        }
        let nonce = Data(nonceBytes)
        let expiry = max(1, rng.next())
        let outcomes = BiometricUnlockClientOutcome.allCases
        let outcome = outcomes[rng.nextIndex(below: outcomes.count)]
        let statuses = UnlockActionStatus.allCases
        let status = statuses[rng.nextIndex(below: statuses.count)]

        guard let challenge = try? UnlockChallengePayload(
                  requestID: requestID,
                  challengeID: challengeID,
                  nonce: nonce,
                  expiresAtUnixSeconds: expiry
              ),
              let approval = try? UnlockApprovalPayload(
                  requestID: requestID,
                  challengeID: challengeID,
                  nonce: nonce,
                  biometricOutcome: outcome
              )
        else {
            preconditionFailure("Generated unlock payload failed validation.")
        }

        let messages: [ControlMessage] = [
            .hostLockState(
                HostLockStatePayload(
                    isScreenLocked: (rng.next() & 1) == 0,
                    isRemoteUnlockEnabled: (rng.next() & 2) == 0,
                    isRemoteUnlockConfigured: (rng.next() & 4) == 0
                )
            ),
            .requestUnlockChallenge(requestID: requestID),
            .unlockChallenge(challenge),
            .submitUnlockApproval(approval),
            .unlockResult(UnlockResultPayload(requestID: requestID, status: status))
        ]

        for message in messages {
            guard let encoded = try? message.encode(),
                  let decoded = try? ControlMessage.decode(encoded),
                  decoded == message
            else {
                preconditionFailure("Biometric unlock ControlMessage failed round-trip.")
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
        precondition(redecoded == decoded, "BiometricUnlock mutated ControlMessage round-trip failed.")
        return 1
    }
}
