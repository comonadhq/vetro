import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Biometric Password Prompt Fill and Directional Guards", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostPasswordFillTests {
    @Test("SecurityAgent fill logs first, types password plus Return, leaks 0 secrets [control:prompt-fill-safety]")
    func systemPromptFillLogsFirstTypesPasswordPlusReturnAndLeaksZeroSecrets() async throws {
        let secret = "Prompt-Secret-42!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let finder = MutablePromptBox(OpenMacPrompt(prompt: .password, window: 101, ownerPID: 42))
        harness.controller.macPromptFinder = finder
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 42, window: .synthetic("w101"), field: .synthetic("f101"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()

        try await harness.controller.enableRemoteUnlock(password: secret, enablePromptFill: true)
        harness.powerPort.setSecureEventInputEnabled(true)

        let requestID = UUID()
        let challenge = try await requestPromptFillChallenge(requestID: requestID, target: .systemPrompt, on: harness)
        #expect(challenge.target == .systemPrompt)
        #expect(challenge.nonce.count == PasswordFillChallengePayload.nonceByteCount)

        let result = try await approveAndSubmit(challenge, on: harness)
        #expect(result == PasswordFillResultPayload(requestID: requestID, status: .filled))

        let actions = harness.injector.recordedActions()
        let typed = actions.compactMap { action -> String? in
            if case let .unicodeText(text) = action { text } else { nil }
        }.joined()
        #expect(typed == secret)
        #expect(actions.contains(.key(
            scancode: HostUnlockPasswordTyper.returnKeyScancode,
            isDown: true,
            modifiers: []
        )))
        #expect(actions.contains(.key(
            scancode: HostUnlockPasswordTyper.returnKeyScancode,
            isDown: false,
            modifiers: []
        )))

        let secretBytes = Data(secret.utf8)
        for payload in harness.capturedWirePayloads() {
            #expect(payload.range(of: secretBytes) == nil)
        }
        let auditText = try readAllAuditFiles(in: harness.auditDir)
        #expect(auditText.contains("password_prompt_fill_attempt"))
        #expect(auditText.contains("\"started\""))
        #expect(auditText.contains("\"filled\""))
        #expect(!auditText.contains(secret))
    }

    @Test("Touch ID prompt waits until Secure Input opens, then fills password")
    func touchIDPromptWaitsForSecureInputThenFills() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let finder = MutablePromptBox(OpenMacPrompt(prompt: .touchID, window: 202, ownerPID: 202))
        harness.controller.macPromptFinder = finder
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 202, window: .synthetic("w202"), field: .synthetic("f202"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: "TouchID-Secret-42!", enablePromptFill: true)

        harness.powerPort.setSecureEventInputEnabled(false)
        let refused = try await requestPromptFillRefusal(requestID: UUID(), target: .systemPrompt, on: harness)
        #expect(refused == .refusedNotReady)

        harness.powerPort.setSecureEventInputEnabled(true)
        let challenge = try await requestPromptFillChallenge(requestID: UUID(), target: .systemPrompt, on: harness)
        let result = try await approveAndSubmit(challenge, on: harness)
        #expect(result.status == .filled)
    }

    @Test("Generic unlocked Secure Input fills password WITHOUT pressing Return [control:prompt-fill-secure-field]")
    func secureFieldFillOmitsReturn() async throws {
        let secret = "Sudo-Pass-99"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 77, window: .synthetic("term-win"), field: .synthetic("term-area"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: secret, enablePromptFill: true)
        harness.powerPort.setSecureEventInputEnabled(true)

        let challenge = try await requestPromptFillChallenge(requestID: UUID(), target: .secureField, on: harness)
        #expect(challenge.target == .secureField)
        let result = try await approveAndSubmit(challenge, on: harness)
        #expect(result.status == .filled)

        let actions = harness.injector.recordedActions()
        let typed = actions.compactMap { action -> String? in
            if case let .unicodeText(text) = action { text } else { nil }
        }.joined()
        #expect(typed == secret)
        #expect(!actions.contains(.key(
            scancode: HostUnlockPasswordTyper.returnKeyScancode,
            isDown: true,
            modifiers: []
        )))
    }

    @Test("Target change, replay, Lock Screen race, and rate limit type 0 keys [control:prompt-fill-guards]")
    func targetChangeReplayLockRaceAndRateLimitTypeZeroKeys() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let finder = MutablePromptBox(OpenMacPrompt(prompt: .password, window: 300, ownerPID: 88))
        harness.controller.macPromptFinder = finder
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 88, window: .synthetic("w300"), field: .synthetic("f300"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: "Guard-Pass-77!", enablePromptFill: true)
        harness.powerPort.setSecureEventInputEnabled(true)

        let targetShiftChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .systemPrompt,
            on: harness
        )
        finder.set(OpenMacPrompt(prompt: .password, window: 301, ownerPID: 88))
        let targetShiftApproval = try makeApproval(targetShiftChallenge)
        #expect(try await submitPromptFillApproval(targetShiftApproval, on: harness).status == .refusedTargetChanged)
        #expect(harness.injector.count() == 0)

        let replayResult = try await submitPromptFillApproval(targetShiftApproval, on: harness)
        #expect(replayResult.status == .refusedExpiredOrReplay)
        #expect(harness.injector.count() == 0)

        let lockRaceChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .systemPrompt,
            on: harness
        )
        harness.powerPort.setScreenLocked(true)
        #expect(try await approveAndSubmit(lockRaceChallenge, on: harness).status == .refusedNotReady)
        #expect(harness.injector.count() == 0)

        harness.powerPort.setScreenLocked(false)
        let rateLimited = try await requestPromptFillRefusal(requestID: UUID(), target: .systemPrompt, on: harness)
        #expect(rateLimited == .refusedRateLimited)
        #expect(harness.injector.count() == 0)
    }

    @Test("Challenge expiry and audit log write failure type 0 keys")
    func expiryAndAuditFailureTypeZeroKeys() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = MutablePromptBox(
            OpenMacPrompt(prompt: .password, window: 305, ownerPID: 305)
        )
        harness.controller.focusedPasswordRecipientReader = {
            FocusedPasswordRecipient(processID: 305, window: .synthetic("w305"), field: .synthetic("f305"))
        }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: "Guard-Pass-77!", enablePromptFill: true)
        harness.powerPort.setSecureEventInputEnabled(true)

        let expiredChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .systemPrompt,
            on: harness
        )
        harness.clockBox.advance(by: Int64(PasswordFillChallengePayload.challengeTTLSeconds + 1))
        #expect(try await approveAndSubmit(expiredChallenge, on: harness).status == .refusedExpiredOrReplay)
        #expect(harness.injector.count() == 0)

        harness.controller.care.unlockAuditWriter = CareAuditWriter(auditLog: FailingPromptAuditLog())
        let logFailChallenge = try await requestPromptFillChallenge(
            requestID: UUID(),
            target: .systemPrompt,
            on: harness
        )
        #expect(try await approveAndSubmit(logFailChallenge, on: harness).status == .failedInjection)
        #expect(harness.injector.count() == 0)
        #expect(harness.controller.lastError != nil)
    }
}

extension HostPasswordFillTests {
    func makeApproval(_ challenge: PasswordFillChallengePayload) throws -> PasswordFillApprovalPayload {
        try PasswordFillApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
    }

    func approveAndSubmit(
        _ challenge: PasswordFillChallengePayload,
        on harness: BiometricUnlockTestHarness
    ) async throws -> PasswordFillResultPayload {
        try await submitPromptFillApproval(makeApproval(challenge), on: harness)
    }

    func requestPromptFillChallenge(
        requestID: UUID,
        target: PasswordFillTarget,
        on harness: BiometricUnlockTestHarness
    ) async throws -> PasswordFillChallengePayload {
        try await harness.send(.passwordFill(.requestChallenge(requestID: requestID, target: target)))
        return try await harness.awaitMessage { message in
            if case let .passwordFill(.challenge(challenge)) = message, challenge.requestID == requestID {
                return challenge
            }
            return nil
        }
    }

    func requestPromptFillRefusal(
        requestID: UUID,
        target: PasswordFillTarget,
        on harness: BiometricUnlockTestHarness
    ) async throws -> PasswordFillStatus {
        try await harness.send(.passwordFill(.requestChallenge(requestID: requestID, target: target)))
        return try await harness.awaitMessage { message in
            if case let .passwordFill(.result(result)) = message, result.requestID == requestID {
                return result.status
            }
            return nil
        }
    }

    func submitPromptFillApproval(
        _ approval: PasswordFillApprovalPayload,
        on harness: BiometricUnlockTestHarness
    ) async throws -> PasswordFillResultPayload {
        try await harness.send(.passwordFill(.submitApproval(approval)))
        return try await harness.awaitMessage { message in
            if case let .passwordFill(.result(result)) = message, result.requestID == approval.requestID {
                return result
            }
            return nil
        }
    }

    func nextPushResult(
        _ requestID: UUID,
        on harness: BiometricUnlockTestHarness
    ) async throws -> ClipboardPushResult {
        try await harness.awaitMessage { message in
            if case let .clipboardPushResult(id, result) = message, id == requestID {
                return result
            }
            return nil
        }
    }

    func readAllAuditFiles(in directory: URL) throws -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    @Test("Secure Input transitions baseline clipboard echo guard even for passwordTextFocus peers")
    func secureInputTransitionBaselinesClipboardEchoGuard() async throws {
        let pasteboard = FakeHostPasteboard(initialText: "before-secure")
        let clock = HostManualClock()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(
                pasteboard: pasteboard,
                clipboardPollInterval: .seconds(30),
                clipboardClock: clock
            ),
            waits: .short
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        try await harness.send(.clientActivity(.foreground))
        try await harness.send(.setClipboardSync(enabled: true, generation: 1))
        await clock.waitForSleeps(1)

        harness.powerPort.setSecureEventInputEnabled(true)
        try await waitUntilMain { harness.controller.surfaceState.lastObservedSecureInput }
        pasteboard.simulateLocalCopy("secret-copied-in-secure-input")
        harness.powerPort.setSecureEventInputEnabled(false)
        try await waitUntilMain { !harness.controller.surfaceState.lastObservedSecureInput }

        clock.advance(by: .seconds(30))
        await clock.waitForSleeps(2)
        try await harness.send(.ping(timestampMs: 909))
        try await harness.awaitPong(timestampMs: 909)

        let leaked = harness.capturedWirePayloads().contains { payload in
            if case let .clipboardFromHost(_, _, text) = try? ControlMessage.decode(payload) {
                return text == "secret-copied-in-secure-input"
            }
            return false
        }
        #expect(!leaked)
    }
}

final class MutablePromptBox: MacPromptFinding {
    private let state: Mutex<OpenMacPrompt?>

    init(_ prompt: OpenMacPrompt?) { state = Mutex(prompt) }
    func set(_ prompt: OpenMacPrompt?) { state.withLock { $0 = prompt } }
    func openPrompt() -> OpenMacPrompt? { state.withLock(\.self) }
}

final class MutableRecipientBox: Sendable {
    private let state: Mutex<FocusedPasswordRecipient?>

    init(_ initial: FocusedPasswordRecipient?) { state = Mutex(initial) }
    var current: FocusedPasswordRecipient? { state.withLock(\.self) }
    func set(_ next: FocusedPasswordRecipient?) { state.withLock { $0 = next } }
}

struct FailingPromptAuditLog: CareAuditLogging {
    let protectedDirectoryPath = "/var/empty/vetro-failing-audit"

    func reserveForConfirm(_: CareAuditAttempt) -> CareAuditReservationToken? { nil }
    func completeConfirm(_: CareAuditAttempt, reservation _: CareAuditReservationToken) -> Bool { false }
    func record(_: CareAuditAttempt) -> Bool { false }
}
