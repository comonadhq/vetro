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

    @Test("HostUnlockPasswordStore writes AfterFirstUnlockThisDeviceOnly when Data Protection Keychain is active")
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
            useDataProtectionKeychain: true,
            environment: [:],
            processEnvironment: [:],
            operations: operations
        )
        let store = HostUnlockPasswordStore(backend: backend)
        try store.savePassword("LocalMacSecret!")
        #expect(capturedAccessibility.withLock { $0 } == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
    }
}
