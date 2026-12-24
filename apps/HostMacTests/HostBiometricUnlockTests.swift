import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Security
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Opt-In Biometric Lock Screen Unlock")
@MainActor
struct HostBiometricUnlockTests {
    @Test("Default-off Host refuses unlock with 0 typed keys and logs refusal [control:host-biometric-unlock]")
    func defaultOffHostRefusesUnlockWithZeroKeys() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }

        let lockState = try await harness.awaitLockState()
        #expect(lockState == HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        ))

        let requestID = UUID()
        let result = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: requestID))
        #expect(result == UnlockResultPayload(requestID: requestID, status: .refusedNotOptedIn))
        #expect(harness.injector.count() == 0)
        #expect(harness.powerPort.wakeCallCount() == 0)

        let entries = harness.auditLog.readEntries()
        #expect(entries.contains {
            $0.action == "biometric_unlock_attempt"
                && $0.requestID == requestID.uuidString
                && $0.result == "refused_not_opted_in"
        })
    }

    @Test("Opted-in unlock wakes display, types locally, releases inputs, restarts capture, and logs 0 password bytes")
    func optedInUnlockEndToEndFlow() async throws {
        let secret = "S3cr3t-Unlock!Pass#63"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        let enabledState = try await harness.awaitLockState()
        #expect(enabledState == HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: true,
            isRemoteUnlockConfigured: true
        ))

        let releaseCountBefore = await harness.controller.inputEngine.releaseInvocationCount
        let startCountBefore = await harness.captureSource.startCallCount()
        await harness.captureSource.simulateDisplayInactive()
        try await waitUntilMain { harness.controller.isCaptureActive == false }

        let requestID = UUID()
        let challenge = try await harness.requestChallenge(requestID: requestID)
        #expect(challenge.requestID == requestID)
        #expect(challenge.nonce.count == UnlockChallengePayload.nonceByteCount)
        #expect(challenge.expiresAtUnixSeconds == UInt64(harness.clockBox.now()) + 30)

        let approval = try UnlockApprovalPayload(
            requestID: requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let outcome = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
        #expect(outcome == UnlockResultPayload(requestID: requestID, status: .unlocked))

        let unlockedState = try await harness.awaitLockState()
        #expect(unlockedState.isScreenLocked == false)
        #expect(harness.powerPort.wakeCallCount() == 1)
        #expect(harness.powerPort.isScreenLocked() == false)
        #expect(await harness.controller.inputEngine.releaseInvocationCount >= releaseCountBefore + 2)
        #expect(await harness.captureSource.startCallCount() > startCountBefore)
        #expect(harness.controller.isCaptureActive == true)

        let typedChars = harness.injector.recordedActions().compactMap { action -> String? in
            if case let .unicodeText(text) = action { return text }
            return nil
        }.joined()
        #expect(typedChars == secret)
        #expect(harness.injector.recordedActions().contains(
            .key(scancode: HostUnlockPasswordTyper.returnKeyScancode, isDown: true, modifiers: [])
        ))

        let rawAuditBytes = try Data(contentsOf: harness.auditLog.activeFileURL)
        let rawAuditText = try #require(String(data: rawAuditBytes, encoding: .utf8))
        #expect(rawAuditText.contains("biometric_unlock_attempt"))
        #expect(rawAuditText.contains("unlocked"))
        #expect(!rawAuditText.contains(secret))

        for wireBytes in harness.capturedWirePayloads() {
            let wireText = String(data: wireBytes, encoding: .utf8) ?? ""
            #expect(!wireText.contains(secret))
            #expect(wireBytes.range(of: Data(secret.utf8)) == nil)
        }
    }

    @Test("Biometry cancelled, failed, or unavailable consumes challenge, types 0 keys, and blocks replay")
    func biometryFailureConsumesChallengeWithZeroKeys() async throws {
        let secret = "Biometry-Failure-Pass!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        for outcome in [BiometricUnlockClientOutcome.cancelled, .failed, .unavailable] {
            harness.clockBox.advance(by: 65)
            let requestID = UUID()
            let challenge = try await harness.requestChallenge(requestID: requestID)
            let deniedApproval = try UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: outcome
            )
            let deniedResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(deniedApproval))
            #expect(deniedResult == UnlockResultPayload(requestID: requestID, status: .refusedBiometryFailed))
            #expect(harness.injector.count() == 0)

            let replayApproval = try UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .authenticated
            )
            let replayResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(replayApproval))
            #expect(replayResult == UnlockResultPayload(requestID: requestID, status: .refusedExpiredOrReplay))
            #expect(harness.injector.count() == 0)
        }
    }

    @Test("Disable and ANY paired iPhone revocation immediately erase Keychain password and active challenges")
    func disableAndAnyPeerRevocationErasePasswordImmediately() async throws {
        let secret = "Revoke-Erase-Secret!"
        let secondPeerKey = NoisePrivateKey()
        let secondPeer = PairedPeer(
            id: "peer-second",
            name: "Second iPhone",
            publicKey: secondPeerKey.publicKey,
            pairedAtUnixSeconds: 1000
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret,
            extraPeers: [secondPeer]
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()
        #expect(try harness.passwordStore.loadPassword() == secret)

        _ = await harness.controller.disableRemoteUnlock()
        #expect(try harness.passwordStore.loadPassword() == nil)
        #expect(harness.controller.biometricUnlock.isEnabled == false)
        #expect(harness.controller.biometricUnlock.isConfigured == false)
        let disabledState = try await harness.awaitLockState()
        #expect(disabledState.isRemoteUnlockEnabled == false)
        #expect(disabledState.isRemoteUnlockConfigured == false)

        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()
        let pendingRequestID = UUID()
        let challenge = try await harness.requestChallenge(requestID: pendingRequestID)

        try await harness.controller.revokePeer(secondPeer)
        #expect(try harness.passwordStore.loadPassword() == nil)
        #expect(harness.controller.biometricUnlock.isEnabled == false)
        #expect(harness.controller.biometricUnlock.isConfigured == false)
        let postRevokeState = try await harness.awaitLockState()
        #expect(postRevokeState.isRemoteUnlockEnabled == false)
        #expect(postRevokeState.isRemoteUnlockConfigured == false)

        let staleApproval = try UnlockApprovalPayload(
            requestID: pendingRequestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let staleResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(staleApproval))
        #expect(staleResult == UnlockResultPayload(requestID: pendingRequestID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        let entries = harness.auditLog.readEntries()
        #expect(entries.contains { $0.action == "biometric_unlock_erase" && $0.result == "disabled" })
        #expect(entries.contains { $0.action == "biometric_unlock_erase" && $0.result == "erased_on_revoke" })
    }

    @Test(
        "Wrong password keeps screen locked, releases all held inputs with biometricUnlock, and logs 0 password bytes"
    )
    func wrongPasswordReportsDidNotClearAndReleasesInputs() async throws {
        let storedWrongSecret = "Wrong-Mac-Password!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: "Actual-Mac-Password!"
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: storedWrongSecret)
        _ = try await harness.awaitLockState()

        let requestID = UUID()
        let challenge = try await harness.requestChallenge(requestID: requestID)
        let approval = try UnlockApprovalPayload(
            requestID: requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let outcome = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
        #expect(outcome == UnlockResultPayload(requestID: requestID, status: .failedUnlockDidNotClear))
        #expect(harness.powerPort.isScreenLocked() == true)
        #expect(await harness.controller.inputEngine.lastReleaseReason == .biometricUnlock)

        let rawAuditText = try String(contentsOf: harness.auditLog.activeFileURL, encoding: .utf8)
        #expect(rawAuditText.contains("failed_unlock_did_not_clear"))
        #expect(!rawAuditText.contains(storedWrongSecret))
    }

    @Test("Coordinator arrows preserve identity, associativity, and ordered Keychain plus audit effects")
    func coordinatorArrowsPreserveLawsAndOrderedEffects() async throws {
        let secret = "Law-Test-Secret!"
        let store = InMemoryHostUnlockPasswordStore()
        let auditLog = InMemoryCareAuditLog()
        let auditWriter = CareAuditWriter(auditLog: auditLog)
        let coordinator = makeLawCoordinator(store: store)
        try await coordinator.enableRemoteUnlock(password: secret, auditWriter: auditWriter)
        let peer = UnlockPeerContext(
            sessionID: UUID(),
            peerPublicKey: NoisePrivateKey().publicKey,
            deviceName: "iPhone"
        )
        let gates = UnlockRuntimeGates(
            isViewOnly: false,
            isAccessibilityTrusted: true,
            unlockSessionState: HostUnlockSessionState(
                isScreenLocked: true,
                isOnConsole: true,
                isLoginDone: true,
                isSecureEventInputEnabled: true
            ),
            isPeerPaired: true
        )
        let requestID = UUID()
        let issued = await coordinator.issueChallenge(
            requestID: requestID,
            peer: peer,
            gates: gates,
            auditWriter: auditWriter
        )
        guard case let .issued(challenge) = issued else {
            Issue.record("Expected issued challenge")
            return
        }
        let trace = LawEffectTrace()
        let hooks = makeLawTestHooks(expectedSecret: secret, trace: trace)
        let approval = try UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let result = await coordinator.evaluateApproval(approval, peer: peer, hooks: hooks, auditWriter: auditWriter)
        #expect(result == UnlockResultPayload(requestID: requestID, status: .unlocked))
        #expect(trace.effects == ["wake", "release", "type:true", "release"])

        let erased = await coordinator.eraseOnDisableOrRevoke(
            reason: .erasedOnRevoke,
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            auditWriter: auditWriter
        )
        #expect(erased)
        #expect(try store.loadPassword() == nil)
        #expect(auditLog.snapshot().map { "\($0.action):\($0.result)" } == [
            "biometric_unlock_opt_in:enabled",
            "biometric_unlock_attempt:challenge_issued", "biometric_unlock_attempt:started",
            "biometric_unlock_attempt:unlocked",
            "biometric_unlock_erase:erased_on_revoke"
        ])
    }

    private func makeLawCoordinator(store: InMemoryHostUnlockPasswordStore) -> HostBiometricUnlockCoordinator {
        HostBiometricUnlockCoordinator(
            services: HostUnlockServices(
                passwordStore: store,
                settings: .inMemory(),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                preReturnSettleDelay: .zero,
                unlockPollInterval: .zero,
                unlockPollAttempts: 1
            ),
            enableBonjour: false,
            clock: { 1_800_000_000 }
        )
    }

    private func makeLawTestHooks(expectedSecret: String, trace: LawEffectTrace) -> UnlockExecutionHooks {
        UnlockExecutionHooks(
            isViewOnly: { false },
            isAccessibilityTrusted: { true },
            unlockSessionState: {
                HostUnlockSessionState(
                    isScreenLocked: trace.isLocked,
                    isOnConsole: true,
                    isLoginDone: true,
                    isSecureEventInputEnabled: trace.isLocked
                )
            },
            isPeerPaired: { true },
            wakeDisplay: {
                trace.effects.append("wake")
                return true
            },
            releaseAllInputs: { trace.effects.append("release") },
            typePassword: { typed, _ in
                trace.effects.append("type:\(typed == expectedSecret)")
                trace.isLocked = false
                return true
            }
        )
    }
}

@MainActor
private final class LawEffectTrace {
    var isLocked = true
    var effects: [String] = []
}
