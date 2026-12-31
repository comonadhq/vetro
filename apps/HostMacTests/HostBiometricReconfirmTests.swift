import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Host Biometric Re-confirm Flow", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostBiometricReconfirmTests {
    @Test("State machine enforces pairing, unlock, single pending prompt, and sanitized client name")
    func stateMachineEnforcesSecurityGuards() {
        var state = HostBiometricReconfirm()
        let key = NoisePrivateKey().publicKey
        let session = UUID()
        let t0 = ContinuousClock.now

        #expect(state.receive(
            BiometricReconfirmPrompt(requestID: UUID(), sessionID: session, peerPublicKey: key, clientName: "iPhone"),
            isScreenUnlocked: true,
            isPeerPaired: false,
            at: t0
        ) == .refused(.refusedNotPaired))

        #expect(state.receive(
            BiometricReconfirmPrompt(requestID: UUID(), sessionID: session, peerPublicKey: key, clientName: "iPhone"),
            isScreenUnlocked: false,
            isPeerPaired: true,
            at: t0
        ) == .refused(.refusedScreenLocked))

        let first = UUID()
        let shown = state.receive(
            BiometricReconfirmPrompt(
                requestID: first,
                sessionID: session,
                peerPublicKey: key,
                clientName: "Alex\niPhone\t16"
            ),
            isScreenUnlocked: true,
            isPeerPaired: true,
            at: t0
        )
        #expect(shown == .shown(BiometricReconfirmPrompt(
            requestID: first,
            sessionID: session,
            peerPublicKey: key,
            clientName: "Alex iPhone 16"
        )))
        #expect(state.receive(
            BiometricReconfirmPrompt(requestID: UUID(), sessionID: session, peerPublicKey: key, clientName: "iPhone"),
            isScreenUnlocked: true,
            isPeerPaired: true,
            at: t0
        ) == .refused(.refusedPending))

        #expect(state.deny(requestID: first)?.requestID == first)
        #expect(state.prompt == nil)
    }

    @Test("State machine enforces 3-per-minute rate limit and clears prompt on screen lock")
    func stateMachineEnforcesRateLimitAndScreenLock() {
        var state = HostBiometricReconfirm()
        let key = NoisePrivateKey().publicKey
        let session = UUID()
        let t0 = ContinuousClock.now

        for offset in 0 ..< 3 {
            let id = UUID()
            let incoming = BiometricReconfirmPrompt(
                requestID: id,
                sessionID: session,
                peerPublicKey: key,
                clientName: "iPhone"
            )
            let outcome = state.receive(incoming, isScreenUnlocked: true, isPeerPaired: true, at: t0 + .seconds(offset))
            if case .shown = outcome {
                _ = state.cancel(requestID: id, sessionID: session)
            } else {
                Issue.record("Expected attempt \(offset + 1) within rate limit to succeed")
            }
        }

        let blocked = BiometricReconfirmPrompt(
            requestID: UUID(),
            sessionID: session,
            peerPublicKey: key,
            clientName: "iPhone"
        )
        #expect(
            state.receive(blocked, isScreenUnlocked: true, isPeerPaired: true, at: t0 + .seconds(10))
                == .refused(.refusedRateLimited)
        )

        let afterWindow = UUID()
        let resumed = BiometricReconfirmPrompt(
            requestID: afterWindow,
            sessionID: session,
            peerPublicKey: key,
            clientName: "iPhone"
        )
        if case let .shown(prompt) = state.receive(
            resumed,
            isScreenUnlocked: true,
            isPeerPaired: true,
            at: t0 + .seconds(61)
        ) {
            #expect(prompt.requestID == afterWindow)
            #expect(state.lockScreen()?.requestID == afterWindow)
            #expect(state.prompt == nil)
        } else {
            Issue.record("Expected attempt after 60s window to succeed")
        }
    }

    @Test("Unlocked Mac pauses all remote input during confirmation and approves without erasing password")
    func unlockedMacPausesRemoteInputAndApprovesLocally() async throws {
        let secret = "Keep-This-Unlock-Secret-99!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let surface = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: secret, enablePromptFill: true)

        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }
        #expect(harness.controller.isRemoteInputPausedForLocalConfirmation)
        #expect(!harness.controller.isApprovalAllowed)
        #expect(harness.controller.hostClipboardSyncPausedForMac)

        let beforeInputCount = harness.injector.count()
        let click = try SurfaceInput(
            surfaceRevision: surface.surfaceRevision,
            event: .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        ).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: click))
        let pushID = UUID()
        try await harness.send(.clipboardPush(requestID: pushID, text: "blocked-during-reconfirm"))
        let pushDecision = try await harness.awaitMessage { message -> ClipboardPushResult? in
            guard case let .clipboardPushResult(id, decision) = message, id == pushID else { return nil }
            return decision
        }
        #expect(pushDecision == .viewOnly)
        #expect(harness.injector.count() == beforeInputCount)

        await harness.controller.resolveBiometricReconfirmApproval(requestID: requestID)
        let resultStatus = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == requestID else { return nil }
            return status
        }
        #expect(resultStatus == .approved)
        #expect(harness.controller.biometricReconfirm.prompt == nil)
        #expect(!harness.controller.isRemoteInputPausedForLocalConfirmation)

        #expect(harness.controller.biometricUnlock.isConfigured)
        #expect(harness.controller.unlockCoordinator.isPromptFillReady)

        try await harness.client.sendFrame(WireFrame(channel: .input, payload: click))
        try await waitUntil { harness.injector.count() > beforeInputCount }

        let auditText = try readAllAuditFiles(in: harness.auditDir)
        #expect(auditText.contains("\"biometric_reconfirm\""))
        #expect(auditText.contains("\"requested\""))
        #expect(auditText.contains("\"approved\""))
    }

    @Test("Locked Mac refuses biometric reconfirm immediately and screen lock closes an open prompt")
    func lockedMacRefusesAndScreenLockClosesPrompt() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        let lockedRequest = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: lockedRequest)))
        let lockedStatus = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == lockedRequest else { return nil }
            return status
        }
        #expect(lockedStatus == .refusedScreenLocked)
        #expect(harness.controller.biometricReconfirm.prompt == nil)

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)

        let openRequest = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: openRequest)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == openRequest }

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        let closedStatus = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == openRequest else { return nil }
            return status
        }
        #expect(closedStatus == .refusedScreenLocked)
        #expect(harness.controller.biometricReconfirm.prompt == nil)
    }

    @Test("Local denial returns denied and restores remote input")
    func localDenialReturnsDenied() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }

        await harness.controller.resolveBiometricReconfirmDenial(requestID: requestID)
        let status = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == requestID else { return nil }
            return status
        }
        #expect(status == .denied)
        #expect(harness.controller.biometricReconfirm.prompt == nil)
        #expect(!harness.controller.isRemoteInputPausedForLocalConfirmation)
    }

    @Test("Pending Mac dialog approval denial is withdrawn with zero clicks during biometric confirmation")
    func pendingDialogDenialBlockedDuringConfirmation() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()

        var denyCalls = 0
        let prompt = try MacPromptApproval(
            prompt: .permission,
            title: "Allow Access",
            message: "An app wants access.",
            allowLabel: "Allow",
            denyLabel: "Don't Allow"
        )
        let askTask = Task { @MainActor in
            await harness.controller.askPhone(
                .macPrompt(prompt),
                onDeny: { _ in
                    denyCalls += 1
                    return .denied
                },
                act: { _ in .done }
            )
        }
        let sentRequest = try await harness.awaitMessage { message -> ApprovalRequest? in
            guard case let .approvalRequest(request) = message else { return nil }
            return request
        }

        let reconfirmID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: reconfirmID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == reconfirmID }
        #expect(!harness.controller.isApprovalAllowed)

        let denyAnswer = try ApprovalAnswer(id: sentRequest.id, nonce: sentRequest.nonce, decision: .denied)
        try await harness.send(.approvalAnswer(denyAnswer))
        let outcome = await askTask.value
        #expect(outcome == .ended(.withdrawn))
        #expect(denyCalls == 0)

        await harness.controller.resolveBiometricReconfirmDenial(requestID: reconfirmID)
    }

    @Test("Confirmation pause blocks Care, Power, FileDrop, and interactive access until closed")
    func confirmationPauseBlocksCarePowerFileDropAndInteractiveAccess() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let sessionID = try #require(harness.controller.activeSessionID)

        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }

        #expect(harness.controller.manualInputBlock == .viewOnly)
        #expect(await harness.controller.evaluateInteractiveAccess(forSession: sessionID) == .refusedViewOnly)
        #expect(harness.controller.careAuthorityRefusalStatus(for: sessionID) == .refusedViewOnly)
        #expect(harness.controller.productivity.fileWriteAuthorityGate == nil)

        let lockReq = UUID()
        try await harness.send(.lockMac(requestID: lockReq))
        let lockResult = try await harness.awaitMessage { message -> PowerActionStatus? in
            if case let .powerActionResult(res) = message, res.requestID == lockReq { res.status } else { nil }
        }
        #expect(lockResult == .refusedViewOnly)
        #expect(!harness.powerPort.isScreenLockedForInput())

        await harness.controller.resolveBiometricReconfirmApproval(requestID: requestID)
        _ = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            if case let .biometricReconfirm(.result(id, status)) = message, id == requestID { status } else { nil }
        }
        #expect(harness.controller.manualInputBlock == nil)
        #expect(await harness.controller.evaluateInteractiveAccess(forSession: sessionID) == .allowed)
        #expect(harness.controller.careAuthorityRefusalStatus(for: sessionID) == nil)
        #expect(harness.controller.productivity.fileWriteAuthorityGate != nil)
    }

    private func waitUntil(
        attempts: Int = 200,
        condition: @MainActor () -> Bool
    ) async throws {
        for _ in 0 ..< attempts {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for biometric reconfirm condition")
    }

    private func readAllAuditFiles(in directory: URL) throws -> String {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        var text = ""
        while let fileURL = enumerator?.nextObject() as? URL {
            if fileURL.pathExtension == "jsonl", let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                text.append(content)
            }
        }
        return text
    }
}
