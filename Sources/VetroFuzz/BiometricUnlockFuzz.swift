import CoreProtocol
import Foundation

struct BiometricUnlockFuzz {
    static let streamSalt: UInt64 = 0xB018_0463_2026_1220

    private static let mutationAlphabet: [UInt8] = [
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x07, 0x0A, 0x0B, 0x2E, 0x2F, 0x30, 0x31, 0x32, 0x6F, 0x70, 0x71, 0xFF
    ]

    private struct GeneratedContext {
        let requestID: UUID
        let challengeID: UUID
        let nonce: Data
        let expiry: UInt64
        let outcome: BiometricUnlockClientOutcome
    }

    private let seeds: [[UInt8]]

    init() throws {
        let requestID = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let challengeID = UUID(uuidString: "66666666-7777-4888-9999-aaaaaaaaaaaa") ?? UUID()
        let nonce = Data(repeating: 0x5A, count: UnlockChallengePayload.nonceByteCount)
        let encodedSeeds = try Self.makeUnlockSeeds(requestID: requestID, challengeID: challengeID, nonce: nonce)
            + Self.makePasswordFillSeeds(requestID: requestID, challengeID: challengeID, nonce: nonce)
        seeds = encodedSeeds.map(Array.init)
    }

    private static func makeUnlockSeeds(requestID: UUID, challengeID: UUID, nonce: Data) throws -> [Data] {
        try [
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
            ControlMessage.unlockResult(UnlockResultPayload(requestID: requestID, status: .unlocked)).encode(),
            ControlMessage.inputBlock(.passwordField).encode()
        ]
    }

    private static func makePasswordFillSeeds(requestID: UUID, challengeID: UUID, nonce: Data) throws -> [Data] {
        let cursor = try TextCursorPlace(surfaceRevision: 7, left: 0.1, top: 0.2, right: 0.3, bottom: 0.4)
        return try [
            ControlMessage.passwordFill(.state(PasswordFillStatePayload(
                isEnabled: true,
                isConfigured: true,
                isSecureInputActive: true
            ))).encode(),
            ControlMessage.passwordFill(.state(PasswordFillStatePayload(
                isEnabled: true,
                isConfigured: true,
                isSecureInputActive: true,
                activeAlertID: requestID
            ))).encode(),
            ControlMessage.passwordFill(.requestChallenge(requestID: requestID, target: .systemPrompt)).encode(),
            ControlMessage.passwordFill(.challenge(PasswordFillChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_800_000_030,
                target: .secureField
            ))).encode(),
            ControlMessage.passwordFill(.submitApproval(PasswordFillApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: .authenticated
            ))).encode(),
            ControlMessage.passwordFill(.result(PasswordFillResultPayload(
                requestID: requestID,
                status: .filled
            ))).encode(),
            ControlMessage.textFocus(TextFocus(
                field: 9,
                isOneLine: true,
                hasSelection: true,
                isPassword: true,
                cursor: cursor
            )).encode(),
            ControlMessage.biometricReconfirm(.request(requestID: requestID)).encode(),
            ControlMessage.biometricReconfirm(.cancel(requestID: requestID)).encode(),
            ControlMessage.biometricReconfirm(.result(requestID: requestID, status: .approved)).encode()
        ]
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let outcomes = BiometricUnlockClientOutcome.allCases
        let context = GeneratedContext(
            requestID: UUID(),
            challengeID: UUID(),
            nonce: Self.makeNonce(rng: &rng),
            expiry: max(1, rng.next()),
            outcome: outcomes[rng.nextIndex(below: outcomes.count)]
        )
        let messages = makeGeneratedUnlockMessages(context, rng: &rng)
            + makeGeneratedPasswordFillMessages(context, rng: &rng)
        for message in messages {
            guard let encoded = try? message.encode(),
                  let decoded = try? ControlMessage.decode(encoded),
                  decoded == message
            else {
                preconditionFailure("Biometric unlock ControlMessage failed round-trip.")
            }
        }
    }

    private static func makeNonce(rng: inout SplitMix64) -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(UnlockChallengePayload.nonceByteCount)
        for _ in 0 ..< 4 {
            var word = rng.next()
            for _ in 0 ..< 8 {
                bytes.append(UInt8(truncatingIfNeeded: word))
                word >>= 8
            }
        }
        return Data(bytes)
    }

    private func makeGeneratedUnlockMessages(
        _ context: GeneratedContext,
        rng: inout SplitMix64
    ) -> [ControlMessage] {
        let statuses = UnlockActionStatus.allCases
        let status = statuses[rng.nextIndex(below: statuses.count)]
        guard let challenge = try? UnlockChallengePayload(
                  requestID: context.requestID,
                  challengeID: context.challengeID,
                  nonce: context.nonce,
                  expiresAtUnixSeconds: context.expiry
              ),
              let approval = try? UnlockApprovalPayload(
                  requestID: context.requestID,
                  challengeID: context.challengeID,
                  nonce: context.nonce,
                  biometricOutcome: context.outcome
              )
        else {
            preconditionFailure("Generated unlock payload failed validation.")
        }
        return [
            .hostLockState(HostLockStatePayload(
                isScreenLocked: (rng.next() & 1) == 0,
                isRemoteUnlockEnabled: (rng.next() & 2) == 0,
                isRemoteUnlockConfigured: (rng.next() & 4) == 0
            )),
            .requestUnlockChallenge(requestID: context.requestID),
            .unlockChallenge(challenge),
            .submitUnlockApproval(approval),
            .unlockResult(UnlockResultPayload(requestID: context.requestID, status: status))
        ]
    }

    private func makeGeneratedPasswordFillMessages(
        _ context: GeneratedContext,
        rng: inout SplitMix64
    ) -> [ControlMessage] {
        let targets = PasswordFillTarget.allCases
        let target = targets[rng.nextIndex(below: targets.count)]
        let statuses = PasswordFillStatus.allCases
        let status = statuses[rng.nextIndex(below: statuses.count)]
        guard let challenge = try? PasswordFillChallengePayload(
                  requestID: context.requestID,
                  challengeID: context.challengeID,
                  nonce: context.nonce,
                  expiresAtUnixSeconds: context.expiry,
                  target: target
              ),
              let approval = try? PasswordFillApprovalPayload(
                  requestID: context.requestID,
                  challengeID: context.challengeID,
                  nonce: context.nonce,
                  biometricOutcome: context.outcome
              )
        else {
            preconditionFailure("Generated password fill payload failed validation.")
        }
        return [
            .passwordFill(.state(PasswordFillStatePayload(
                isEnabled: (rng.next() & 1) == 0,
                isConfigured: (rng.next() & 2) == 0,
                isSecureInputActive: (rng.next() & 4) == 0,
                activeAlertID: (rng.next() & 8) == 0 ? context.requestID : nil
            ))),
            .passwordFill(.requestChallenge(requestID: context.requestID, target: target)),
            .passwordFill(.challenge(challenge)),
            .passwordFill(.submitApproval(approval)),
            .passwordFill(.result(PasswordFillResultPayload(requestID: context.requestID, status: status))),
            .textFocus(TextFocus(
                field: UInt32(truncatingIfNeeded: rng.next()),
                isOneLine: (rng.next() & 1) == 0,
                hasSelection: (rng.next() & 2) == 0,
                isPassword: (rng.next() & 4) == 0,
                cursor: nil
            )),
            .biometricReconfirm(.request(requestID: context.requestID)),
            .biometricReconfirm(.cancel(requestID: context.requestID)),
            .biometricReconfirm(.result(
                requestID: context.requestID,
                status: BiometricReconfirmStatus.allCases[
                    rng.nextIndex(below: BiometricReconfirmStatus.allCases.count)
                ]
            ))
        ]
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
