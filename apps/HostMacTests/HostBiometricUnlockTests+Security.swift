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

@Suite("Host Biometric Unlock Security Boundaries")
@MainActor
struct HostBiometricUnlockSecurityTests {
    @Test("Replay, expired nonce, wrong nonce, and 3-per-60s rate limit refuse with 0 keys")
    func replayExpiryMismatchAndRateLimitBoundaries() async throws {
        let secret = "Rate-Limit-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        let expiredID = UUID()
        let expiredChallenge = try await harness.requestChallenge(requestID: expiredID)
        harness.clockBox.advance(by: 31)
        let expiredApproval = try UnlockApprovalPayload(
            requestID: expiredID,
            challengeID: expiredChallenge.challengeID,
            nonce: expiredChallenge.nonce,
            biometricOutcome: .authenticated
        )
        let expiredResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(expiredApproval))
        #expect(expiredResult == UnlockResultPayload(requestID: expiredID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        let badNonceID = UUID()
        let badNonceChallenge = try await harness.requestChallenge(requestID: badNonceID)
        var flippedNonce = badNonceChallenge.nonce
        flippedNonce[0] ^= 0xFF
        let badNonceApproval = try UnlockApprovalPayload(
            requestID: badNonceID,
            challengeID: badNonceChallenge.challengeID,
            nonce: flippedNonce,
            biometricOutcome: .authenticated
        )
        let badNonceResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(badNonceApproval))
        #expect(badNonceResult == UnlockResultPayload(requestID: badNonceID, status: .refusedExpiredOrReplay))
        #expect(harness.injector.count() == 0)

        harness.clockBox.advance(by: 60)
        for _ in 0 ..< 3 {
            let attemptID = UUID()
            let challenge = try await harness.requestChallenge(requestID: attemptID)
            let approval = try UnlockApprovalPayload(
                requestID: attemptID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .failed
            )
            let result = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
            #expect(result == UnlockResultPayload(requestID: attemptID, status: .refusedBiometryFailed))
        }

        let fourthID = UUID()
        let rateLimited = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: fourthID))
        #expect(rateLimited == UnlockResultPayload(requestID: fourthID, status: .refusedRateLimited))
        #expect(harness.injector.count() == 0)

        harness.clockBox.advance(by: 60)
        let afterWindowID = UUID()
        let renewedChallenge = try await harness.requestChallenge(requestID: afterWindowID)
        #expect(renewedChallenge.requestID == afterWindowID)
    }

    @Test("View-only, untrusted Accessibility, unlocked screen, and Keychain outage refuse with 0 keys")
    func runtimeGateRefusalsTypeZeroKeys() async throws {
        let secret = "Gate-Refusal-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        await harness.controller.setViewOnly(true)
        let viewOnlyID = UUID()
        let viewOnlyResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: viewOnlyID))
        #expect(viewOnlyResult == UnlockResultPayload(requestID: viewOnlyID, status: .refusedViewOnly))
        await harness.controller.setViewOnly(false)

        harness.powerPort.setScreenLocked(false)
        let unlockedID = UUID()
        let unlockedResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: unlockedID))
        #expect(unlockedResult == UnlockResultPayload(requestID: unlockedID, status: .refusedNotLocked))
        harness.powerPort.setScreenLocked(true)

        harness.accessibilityChecker.setTrusted(false)
        let noAccessID = UUID()
        let noAccessResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: noAccessID))
        #expect(noAccessResult == UnlockResultPayload(requestID: noAccessID, status: .refusedAccessibilityDenied))
        harness.accessibilityChecker.setTrusted(true)
        await harness.controller.recheckPermissions()
        await harness.controller.setViewOnly(false)

        harness.passwordStore.setLoadError(.keychainUnavailable("login keychain locked"))
        let keychainID = UUID()
        let keychainResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: keychainID))
        #expect(keychainResult == UnlockResultPayload(requestID: keychainID, status: .failedKeychainUnavailable))
        #expect(harness.injector.count() == 0)
    }

    @Test("HostUnlockPasswordStore asks for a password that this Mac can read after the first unlock")
    func passwordStoreUsesAfterFirstUnlockAttribute() throws {
        let capturedAccessibility = Mutex<String?>(nil)
        let operations = SecurityKeychainOperations(
            copyMatching: { _, _ in SecurityKeychainOperations.statusItemNotFound },
            update: { _, attributes in
                if let dict = attributes as? [String: Any],
                   let value = dict[kSecAttrAccessible as String] as? String {
                    capturedAccessibility.withLock { $0 = value }
                }
                return SecurityKeychainOperations.statusItemNotFound
            },
            add: { attributes, _ in
                if let dict = attributes as? [String: Any],
                   let value = dict[kSecAttrAccessible as String] as? String {
                    capturedAccessibility.withLock { $0 = value }
                }
                return SecurityKeychainOperations.statusSuccess
            },
            delete: { _ in SecurityKeychainOperations.statusSuccess }
        )
        let backend = SystemKeychainRecordBackend(
            environment: [:],
            processEnvironment: [:],
            operations: operations
        )
        let store = HostUnlockPasswordStore(backend: backend)
        try store.savePassword("LocalMacSecret!")
        #expect(capturedAccessibility.withLock { $0 } == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
    }

    private static let blockedLockInputs: [InputEvent] = [
        .key(scancode: 0, isDown: true, modifiers: []),
        .key(scancode: 0, isDown: false, modifiers: []),
        .pointerMove(normalizedX: 0.25, normalizedY: 0.25),
        .pointerButton(button: .left, isDown: true, normalizedX: 0.25, normalizedY: 0.25),
        .scroll(deltaX: 0, deltaY: -6, isPrecise: true),
        .systemAction(.spotlight),
        .contentZoom(phase: .changed, magnificationDelta: 0.2),
        .dictatedText("blocked-password")
    ]

    @Test("Locked Host blocks regular input and releases holds [control:host-lock-input-guard]")
    func lockedHostBlocksRegularInputAndReleasesHeldInputs() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }

        let surface = try await harness.awaitNextSurfaceOutcome()
        #expect(surface.surfaceRevision > 0)

        try await sendSurfaceInput(
            .key(scancode: 0, isDown: true, modifiers: [.shift]),
            revision: surface.surfaceRevision,
            on: harness
        )
        try await sendSurfaceInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
            revision: surface.surfaceRevision,
            on: harness
        )
        try await flushInputBarrier(timestampMs: 101, on: harness)
        #expect(harness.injector.count() >= 2)
        #expect(await harness.controller.inputEngine.hasHeldInputs)
        let countBeforeLock = harness.injector.count()

        harness.powerPort.setScreenLocked(true)
        await harness.controller.handleObservedScreenLockChange(true)
        #expect(await harness.controller.inputEngine.hasHeldInputs == false)
        let lockReleaseActions = Array(harness.injector.recordedActions().dropFirst(countBeforeLock))
        #expect(lockReleaseActions == [
            .mouseButton(button: .left, isDown: false, x: 960, y: 540),
            .key(scancode: 0, isDown: false, modifiers: []),
            .modifierFlags([])
        ])
        let countAfterLock = harness.injector.count()

        for event in Self.blockedLockInputs {
            try await sendSurfaceInput(event, revision: surface.surfaceRevision, on: harness)
        }
        try await flushInputBarrier(timestampMs: 102, on: harness)
        #expect(harness.injector.count() == countAfterLock)
        #expect(harness.controller.lastError == nil)

        harness.powerPort.setScreenLocked(false)
        await harness.controller.handleObservedScreenLockChange(false)
        try await sendSurfaceInput(
            .key(scancode: 4, isDown: true, modifiers: [.command]),
            revision: surface.surfaceRevision,
            on: harness
        )
        try await flushInputBarrier(timestampMs: 103, on: harness)
        #expect(await harness.controller.inputEngine.hasHeldInputs)
        let countBeforeLockMac = harness.injector.count()

        try await harness.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.lockMac(requestID: UUID()).encode())
        )
        #expect(try await harness.awaitLockState().isScreenLocked)
        #expect(await harness.controller.inputEngine.hasHeldInputs == false)
        let lockMacReleaseActions = Array(harness.injector.recordedActions().dropFirst(countBeforeLockMac))
        #expect(lockMacReleaseActions == [
            .key(scancode: 4, isDown: false, modifiers: []),
            .modifierFlags([])
        ])
    }

    @Test("Locked Host blocks regular input while opt-in Remote Unlock still types the stored password")
    func lockedHostBlocksRegularInputWhileOptInRemoteUnlockStillSucceeds() async throws {
        let secret = "OptIn-Unlock-42!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        let surface = try await harness.awaitNextSurfaceOutcome()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        try await sendSurfaceInput(
            .dictatedText("regular-channel-bypass"),
            revision: surface.surfaceRevision,
            on: harness
        )
        try await flushInputBarrier(timestampMs: 301, on: harness)
        #expect(harness.injector.count() == 0)

        let requestID = UUID()
        let challenge = try await harness.requestChallenge(requestID: requestID)
        let approval = try UnlockApprovalPayload(
            requestID: requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let result = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
        #expect(result == UnlockResultPayload(requestID: requestID, status: .unlocked))
        #expect(harness.powerPort.isScreenLocked() == false)
        #expect(harness.injector.count() > 0)
    }
}

extension HostBiometricUnlockSecurityTests {
    @Test("Unlocked Host allows modern manual Secure Input [control:host-secure-input-guard]")
    func unlockedHostAllowsModernSecureInput() async throws {
        let modern = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await modern.stop() } }
        let modernSurface = try await modern.awaitNextSurfaceOutcome()
        modern.powerPort.setSecureEventInputEnabled(true)
        try await sendSurfaceInput(.typedText("abc"), revision: modernSurface.surfaceRevision, on: modern)
        try await flushInputBarrier(timestampMs: 200, on: modern)
        #expect(modern.injector.recordedActions() == [.unicodeText("abc")])
        #expect(modern.controller.lastError == nil)
    }

    @Test("Unlocked Host keeps legacy peers blocked during Secure Input")
    func unlockedHostBlocksLegacyPeersDuringSecureInput() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        try await harness.send(.hello(HelloPayload(
            deviceName: "Older iPhone",
            supportsHEVC: true,
            features: .v1Baseline.subtracting(.passwordTextFocus)
        )))

        let surface = try await harness.awaitNextSurfaceOutcome()
        #expect(surface.surfaceRevision > 0)

        try await sendSurfaceInput(
            .key(scancode: 1, isDown: true, modifiers: [.option]),
            revision: surface.surfaceRevision,
            on: harness
        )
        try await flushInputBarrier(timestampMs: 201, on: harness)
        #expect(await harness.controller.inputEngine.hasHeldInputs)
        let countBeforeSecureInput = harness.injector.count()

        harness.powerPort.setSecureEventInputEnabled(true)
        try await sendSurfaceInput(.dictatedText("must-not-inject"), revision: surface.surfaceRevision, on: harness)
        try await flushInputBarrier(timestampMs: 202, on: harness)

        #expect(await harness.controller.inputEngine.hasHeldInputs == false)
        let secureInputReleaseActions = Array(harness.injector.recordedActions().dropFirst(countBeforeSecureInput))
        #expect(secureInputReleaseActions == [
            .key(scancode: 1, isDown: false, modifiers: []),
            .modifierFlags([])
        ])
        let countAfterRelease = harness.injector.count()

        let blockedInputs: [InputEvent] = [
            .key(scancode: 2, isDown: true, modifiers: []),
            .pointerMove(normalizedX: 0.3, normalizedY: 0.4),
            .pointerButton(button: .left, isDown: true, normalizedX: 0.3, normalizedY: 0.4),
            .dictatedText("still-blocked")
        ]
        for event in blockedInputs {
            try await sendSurfaceInput(event, revision: surface.surfaceRevision, on: harness)
        }
        try await flushInputBarrier(timestampMs: 203, on: harness)
        #expect(harness.injector.count() == countAfterRelease)
        #expect(harness.controller.lastError == nil)

        harness.powerPort.setSecureEventInputEnabled(false)
        try await sendSurfaceInput(
            .pointerMove(normalizedX: 0.6, normalizedY: 0.4),
            revision: surface.surfaceRevision,
            on: harness
        )
        try await flushInputBarrier(timestampMs: 204, on: harness)
        #expect(harness.injector.count() == countAfterRelease + 1)
    }

    private func sendSurfaceInput(
        _ event: InputEvent,
        revision: UInt64,
        on harness: BiometricUnlockTestHarness
    ) async throws {
        let payload = try SurfaceInput(surfaceRevision: revision, event: event).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: payload))
    }

    private func flushInputBarrier(timestampMs: UInt64, on harness: BiometricUnlockTestHarness) async throws {
        let ping = try ControlMessage.ping(timestampMs: timestampMs).encode()
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: ping))
        try await harness.awaitPong(timestampMs: timestampMs)
    }
}
