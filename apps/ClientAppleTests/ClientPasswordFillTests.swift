import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import UIKit
@testable import VetroClient

@Suite("Client Biometric Password Prompt Fill and Directional Clipboard", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientPasswordFillTests {
    @Test(
        "iPhone and iPad complete biometric password fill for system prompts [control:client-password-fill-biometrics]",
        arguments: [true, false]
    )
    func phoneAndPadCompletePasswordFill(isPhone: Bool) async throws {
        let authReasons = Mutex<[String]>([])
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { isPhone },
            evaluateBiometrics: { reason in
                authReasons.withLock { $0.append(reason) }
                return .authenticated
            },
            readBiometricState: { pairedBiometrics }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test complete") } }

        try await transport.enqueueControl(.macPrompt(.password))
        try await transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: true
        ))))
        try await waitForCondition { store.canOfferBiometricPasswordFill(for: .systemPrompt) }
        #expect(store.canOfferMacPasswordButtonInBar)
        #expect(store.preferredPasswordFillTarget == .systemPrompt)
        #expect(store.macPromptMessage(for: .password).key == "Mac asks for your password.")

        let requestID = try #require(await store.requestBiometricPasswordFill(target: .systemPrompt))
        try await waitForCondition {
            await transport.sentControlMessages.contains(
                .passwordFill(.requestChallenge(requestID: requestID, target: .systemPrompt))
            )
        }

        let challengeID = UUID()
        let nonce = Data(repeating: 0x5A, count: PasswordFillChallengePayload.nonceByteCount)
        let challenge = try PasswordFillChallengePayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: 1_900_000_030,
            target: .systemPrompt
        )
        try await transport.enqueueControl(.passwordFill(.challenge(challenge)))

        let expectedApproval = try PasswordFillApprovalPayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            biometricOutcome: .authenticated
        )
        try await waitForCondition {
            await transport.sentControlMessages.contains(.passwordFill(.submitApproval(expectedApproval)))
        }
        #expect(authReasons.withLock(\.count) == 1)

        try await transport.enqueueControl(
            .passwordFill(.result(PasswordFillResultPayload(requestID: requestID, status: .filled)))
        )
        try await waitForCondition { !store.passwordFillState.isInProgress }
        #expect(store.passwordFillState.noticeMessage?.key == "Mac password filled.")
        #expect(!store.passwordFillState.isFailureNotice)
    }

    @Test("Changed pairing biometrics refuses password fill and Touch ID sheet shows hint before password field opens")
    func changedBiometricsRefusesAndTouchIDHintAppears() async throws {
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in .authenticated },
            readBiometricState: { Data("changed-face".utf8) }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test complete") } }

        try await transport.enqueueControl(.macPrompt(.touchID))
        try await transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: false
        ))))
        try await waitForCondition {
            store.screenState.macPrompt == .touchID && store.isPasswordPromptFillReadyOnMac
        }
        #expect(!store.canOfferBiometricPasswordFill(for: .systemPrompt))
        #expect(store.macPromptMessage(for: .touchID) == store.faceIDLockController.lockPresentation.touchIDPromptHint)

        try await transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: true
        ))))
        try await waitForCondition { store.canOfferBiometricPasswordFill(for: .systemPrompt) }

        #expect(await store.requestBiometricPasswordFill(target: .systemPrompt) == nil)
        #expect(store.passwordFillState.isFailureNotice)
        #expect(store.passwordFillState.noticeMessage != nil)
        #expect(store.passwordFillState.noticeMessage == store.biometryRefusal)
        let sent = await transport.sentControlMessages
        #expect(!sent.contains {
            if case .passwordFill(.requestChallenge) = $0 { true } else { false }
        })
    }

    @Test("Directional clipboard permits Client push during prompts while pausing Ask")
    func directionalClipboardAndAskPause() async throws {
        let (store, transport) = try await makeConnectedStore(
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in .authenticated },
                readBiometricState: { pairedBiometrics }
            )
        )
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await transport.enqueueControl(.askReadiness(isOn: true))
        try await waitForCondition { store.canAsk }

        store.handleIncomingTextFocus(TextFocus(field: 4, isOneLine: true, isPassword: true, cursor: nil))
        #expect(!store.blocksManualInputOnMac)
        #expect(store.needsActionOnMac)
        #expect(!store.canAsk)

        let savedPasteboard = UIPasteboard.general.string
        defer { UIPasteboard.general.string = savedPasteboard }
        UIPasteboard.general.string = "secret-from-phone"
        await store.pushClipboardToHost()
        try await waitForCondition {
            let messages = await transport.sentControlMessages
            return messages.contains {
                if case let .clipboardPush(_, text) = $0 { text == "secret-from-phone" } else { false }
            }
        }

        store.handleIncomingMacPrompt(.permission)
        #expect(!store.blocksManualInputOnMac)
        #expect(store.needsActionOnMac)
        #expect(!store.canOfferBiometricPasswordFill(for: .secureField))
        #expect(
            store.macPromptMessage(for: .permission).key
                == "Permission prompt on the Mac. You can allow, deny, or tap it."
        )
    }

    @Test(
        "Password fill resigns secure field before Face ID and keeps App Lock unlocked [control:password-fill-applock]"
    )
    func passwordFillResignsPasswordFieldBeforeBiometricsWithAppLockEnabled() async throws {
        let gate = PasswordFillBiometricGate()
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in await gate.wait() },
            readBiometricState: { pairedBiometrics }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test complete") } }

        #expect(store.faceIDLockController.enableLock())
        store.handleIncomingTextFocus(TextFocus(field: 7, isOneLine: true, isPassword: true, cursor: nil))
        try await transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: true
        ))))
        try await waitForCondition { store.canOfferBiometricPasswordFill(for: .secureField) }

        let fakeInput = TrackingPasswordResponder()
        store.phoneTyping.passwordInput = fakeInput
        #expect(store.keyboardResponderMode == .phonePassword)

        let requestID = try #require(await store.requestBiometricPasswordFill(target: .secureField))
        #expect(!fakeInput.isFirstResponder)
        #expect(fakeInput.resignCount == 1)
        #expect(fakeInput.usedLeaveToResign)
        #expect(store.keyboardResponderMode != .phonePassword)
        #expect(store.isResponderFocused)

        let challenge = try PasswordFillChallengePayload(
            requestID: requestID,
            challengeID: UUID(),
            nonce: Data(repeating: 0x3C, count: PasswordFillChallengePayload.nonceByteCount),
            expiresAtUnixSeconds: 1_900_000_030,
            target: .secureField
        )
        try await transport.enqueueControl(.passwordFill(.challenge(challenge)))
        try await waitForCondition { store.passwordFillState.isAuthenticating }

        await store.handleScenePhaseChange(.inactive)
        #expect(!store.faceIDLockController.isLocked)

        await gate.resume(with: .authenticated)
        await store.awaitPendingPasswordFillTaskForTesting()
        await store.handleScenePhaseChange(.active)
        #expect(!store.faceIDLockController.isLocked)

        try await waitForCondition {
            await transport.sentControlMessages.contains {
                if case let .passwordFill(.submitApproval(approval)) = $0 {
                    approval.requestID == requestID && approval.biometricOutcome == .authenticated
                } else {
                    false
                }
            }
        }
    }

    private func makeConnectedStore(
        authenticator: MacUnlockBiometricAuthenticator
    ) async throws -> (WorkspaceStore, ScriptedHostUpdateTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let hostKey = NoisePrivateKey().publicKey
        let record = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.20:51234"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 1000,
                biometricState: pairedBiometrics
            )
        )
        let transport = ScriptedHostUpdateTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: CountingPrivacyAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: authenticator,
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    private func waitForCondition(
        timeout: Duration = .seconds(5),
        condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for ClientPasswordFillTests condition")
    }
}

extension ClientPasswordFillTests {
    @Test("CloudAlert Allow on a password prompt opens the live prompt without blind password fill")
    func passwordPromptAlertAllowDoesNotAutoFillBlind() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let mac = NoisePrivateKey()
        let identities = ClientIdentityStore(backend: keychain)
        let identity = try identities.loadOrCreateStaticKey().key
        let transport = ScriptedHostUpdateTransport()
        let tokenStore = InMemoryPairingBiometricTokenStore()
        #expect(tokenStore.enrollToken(forHostPublicKeyHex: mac.publicKey.hexString))
        let biometry = Data("owner-face".utf8)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: identities,
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: AvailableBiometricAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { biometry },
                tokenStore: tokenStore
            ),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        try await store.hostStore.saveHost(PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: mac.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            biometricBinding: .currentSetToken(stateHash: biometry)
        ))
        store.alerts = ClientAlerts(preferences: InMemoryClientPreferenceBackend())
        await store.loadPairedHosts()
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        #expect(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(await store.unlockWithFaceID())

        let alertID = UUID()
        let now = UInt64(Date.now.timeIntervalSince1970)
        let seal = try ApprovalAlertSeal(host: mac, client: identity.publicKey)
        let sealed = try #require(seal.seal(ApprovalAlert(id: alertID, endsAtUnixSeconds: now + 60))).sealed
        await store.openAlert(sealed, atUnixSeconds: now, action: .allow)
        try await waitForCondition { store.connectionState.isConnected }
        defer { Task { await store.disconnect(reason: "finished") } }

        try await transport.enqueueControl(.macPrompt(.password))
        try await transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: true,
            activeAlertID: alertID
        ))))
        try await waitForCondition { store.alerts.pendingAlertAction == nil }
        try await Task.sleep(for: .milliseconds(50))

        #expect(store.visibleMacPrompt == .password)
        #expect(await !transport.sentControlMessages.contains {
            if case .passwordFill(.requestChallenge) = $0 { true } else { false }
        })
    }
}

private actor PasswordFillBiometricGate {
    private var continuation: CheckedContinuation<BiometricUnlockClientOutcome, Never>?
    private var queued: BiometricUnlockClientOutcome?

    func wait() async -> BiometricUnlockClientOutcome {
        if let queued {
            self.queued = nil
            return queued
        }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func resume(with outcome: BiometricUnlockClientOutcome) {
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: outcome)
        } else {
            queued = outcome
        }
    }
}

@MainActor
private final class TrackingPasswordResponder: PhonePasswordTextInput {
    var isFirstResponder = true
    var isLeaving = false
    var hasWindow = true
    var resignCount = 0
    var usedLeaveToResign = false

    func clearAndForget() {}

    func leave(_ change: () -> Bool) {
        isLeaving = true
        _ = change()
        isLeaving = false
    }

    func focusAsFirstResponder() -> Bool {
        isFirstResponder = true
        return true
    }

    func resignAsFirstResponder() -> Bool {
        resignCount += 1
        usedLeaveToResign = isLeaving
        isFirstResponder = false
        return true
    }
}
