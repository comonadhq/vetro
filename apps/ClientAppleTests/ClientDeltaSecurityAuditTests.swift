import CoreProtocol
import CryptoNoise
import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

@MainActor
private struct AuditFixture {
    let store: WorkspaceStore
    let transport: ScriptedHostUpdateTransport
    let hostKeyHex: String
}

@Suite("Client Delta Security Audit Regression Tests", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientDeltaSecurityAuditTests {
    private let initialHash = Data("paired-face-v1".utf8)

    @Test("Enrolling a new face cannot bypass ADR 0017 via App Lock or Off [control:biometric-current-set-enforcement]")
    func newFaceEnrollmentCannotBypassViaAppLockOrOffPolicy() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let currentHash = Mutex(initialHash)
        let fixture = try await makeConnectedStore(
            tokenStore: tokenStore,
            readBiometricState: { currentHash.withLock(\.self) }
        )
        let store = fixture.store
        let transport = fixture.transport
        defer { Task { await store.disconnect(reason: "test complete") } }

        #expect(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.background)
        currentHash.withLock { $0 = Data("enrolled-face-v2".utf8) }
        tokenStore.simulateBiometricSetChangedKeepingAttributeRow()

        await store.handleScenePhaseChange(.active)
        #expect(await store.unlockWithFaceID())
        #expect(store.biometricDecisionForMacAction == .requireFreshPrompt)

        try await enableSystemPasswordFill(store: store, transport: transport)
        let fillID = try #require(await store.requestBiometricPasswordFill(target: .systemPrompt))
        let challenge = try PasswordFillChallengePayload(
            requestID: fillID,
            challengeID: UUID(),
            nonce: Data(repeating: 0x61, count: PasswordFillChallengePayload.nonceByteCount),
            expiresAtUnixSeconds: 1_900_000_030,
            target: .systemPrompt
        )
        try await transport.enqueueControl(.passwordFill(.challenge(challenge)))
        try await waitForCondition { tokenStore.verifyCount == 1 }
        await store.awaitPendingPasswordFillTaskForTesting()

        #expect(!tokenStore.hasValidToken(forHostPublicKeyHex: fixture.hostKeyHex))
        #expect(store.pairingBiometrics == .changed && store.canOfferBiometricReconfirm)
        let approvedSent = await transport.sentControlMessages.contains {
            if case let .passwordFill(.submitApproval(approval)) = $0 {
                approval.requestID == fillID && approval.biometricOutcome == .authenticated
            } else {
                false
            }
        }
        #expect(!approvedSent)
    }

    @Test("Off policy still forces current-set verification after biometric change and OS updates heal cleanly")
    func offPolicyForcesVerificationAndOSUpdateHeals() async throws {
        let offTokens = InMemoryPairingBiometricTokenStore()
        let offHash = Mutex(initialHash)
        let offFixture = try await makeConnectedStore(
            tokenStore: offTokens,
            readBiometricState: { offHash.withLock(\.self) }
        )
        defer { Task { await offFixture.store.disconnect(reason: "test complete") } }

        offFixture.store.setMacActionBiometricPolicy(.off)
        offHash.withLock { $0 = Data("enrolled-face-off".utf8) }
        offTokens.simulateBiometricSetChangedKeepingAttributeRow()
        #expect(offFixture.store.biometricDecisionForMacAction == .requireFreshPrompt)

        let promptRequest = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x62, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(MacPromptApproval(
                prompt: .permission,
                title: "Camera Access",
                message: "Allow camera?",
                allowLabel: "Allow",
                denyLabel: "Don't Allow"
            ))
        )
        offFixture.store.applyApprovalControl(.approvalRequest(promptRequest))
        offFixture.store.approvalStripAppeared(at: .now - .seconds(1))
        offFixture.store.approveInline(promptRequest.id)
        try await waitForCondition { offTokens.verifyCount == 1 && offFixture.store.pairingBiometrics == .changed }
        #expect(!offTokens.hasValidToken(forHostPublicKeyHex: offFixture.hostKeyHex))
        #expect(offFixture.store.canOfferBiometricReconfirm)
        let approvedInline = await offFixture.transport.sentControlMessages.contains {
            if case let .approvalAnswer(answer) = $0 {
                answer.id == promptRequest.id && answer.decision == .approved
            } else {
                false
            }
        }
        #expect(!approvedInline)

        let osTokens = InMemoryPairingBiometricTokenStore()
        let osHash = Mutex(initialHash)
        let osFixture = try await makeConnectedStore(
            tokenStore: osTokens,
            readBiometricState: { osHash.withLock(\.self) }
        )
        defer { Task { await osFixture.store.disconnect(reason: "test complete") } }

        osFixture.store.grantForegroundBiometricTrust()
        osHash.withLock { $0 = Data("ios-27.3-os-update".utf8) }
        #expect(osFixture.store.pairingBiometrics == .needsTokenVerification)
        #expect(osFixture.store.biometricDecisionForMacAction == .requireFreshPrompt)

        try await enableSystemPasswordFill(store: osFixture.store, transport: osFixture.transport)
        try await completePasswordFill(store: osFixture.store, transport: osFixture.transport, nonceByte: 0x63)
        await osFixture.store.awaitPendingPasswordFillTaskForTesting()
        #expect(osTokens.verifyCount == 1 && osFixture.store.pairingBiometrics == .same)
        #expect(osFixture.store.biometricDecisionForMacAction == .proceedWithoutPrompt)

        try await completePasswordFill(store: osFixture.store, transport: osFixture.transport, nonceByte: 0x64)
        #expect(osTokens.verifyCount == 1)
    }

    @Test("Refused biometric state stops in-flight unlock, password fill, approval, and Ask without prompting")
    func refusedBiometricStateStopsInFlightActions() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let fixture = try await makeConnectedStore(tokenStore: tokenStore, readBiometricState: { self.initialHash })
        let store = fixture.store
        let transport = fixture.transport
        defer { Task { await store.disconnect(reason: "test complete") } }

        try await transport.enqueueControl(.hostLockState(HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: true,
            isRemoteUnlockConfigured: true
        )))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        let unlockID = try #require(await store.requestBiometricMacUnlock())
        tokenStore.simulateBiometricChange()
        let unlockChallenge = try UnlockChallengePayload(
            requestID: unlockID,
            challengeID: UUID(),
            nonce: Data(repeating: 0x71, count: UnlockChallengePayload.nonceByteCount),
            expiresAtUnixSeconds: 1_900_000_030
        )
        try await transport.enqueueControl(.unlockChallenge(unlockChallenge))
        try await waitForCondition { !store.macUnlockState.isInProgress }
        #expect(tokenStore.verifyCount == 0)
        #expect(await transport.sentControlMessages.contains {
            if case let .submitUnlockApproval(approval) = $0 {
                approval.requestID == unlockID && approval.biometricOutcome == .cancelled
            } else { false }
        })

        #expect(tokenStore.enrollToken(forHostPublicKeyHex: fixture.hostKeyHex))
        try await transport.enqueueControl(.hostLockState(HostLockStatePayload(
            isScreenLocked: false,
            isRemoteUnlockEnabled: true,
            isRemoteUnlockConfigured: true
        )))
        try await waitForCondition { !store.isMacLocked }
        try await enableSystemPasswordFill(store: store, transport: transport)

        let fillID = try #require(await store.requestBiometricPasswordFill(target: .systemPrompt))
        tokenStore.simulateBiometricChange()
        let fillChallenge = try PasswordFillChallengePayload(
            requestID: fillID,
            challengeID: UUID(),
            nonce: Data(repeating: 0x72, count: PasswordFillChallengePayload.nonceByteCount),
            expiresAtUnixSeconds: 1_900_000_030,
            target: .systemPrompt
        )
        try await transport.enqueueControl(.passwordFill(.challenge(fillChallenge)))
        try await waitForCondition { !store.passwordFillState.isInProgress }
        #expect(tokenStore.verifyCount == 0)
        #expect(await transport.sentControlMessages.contains {
            if case let .passwordFill(.submitApproval(approval)) = $0 {
                approval.requestID == fillID && approval.biometricOutcome == .cancelled
            } else { false }
        })
    }

    @Test("Privacy cover is not suppressed by awaiting challenge or unfocused password bar and restores on cancel")
    func privacyCoverNotSuppressedByAwaitingOrUnfocusedPasswordBar() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let fixture = try await makeConnectedStore(tokenStore: tokenStore, readBiometricState: { self.initialHash })
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }

        #expect(store.faceIDLockController.enableLock())
        try await enableSystemPasswordFill(store: store, transport: fixture.transport)
        _ = try #require(await store.requestBiometricPasswordFill(target: .systemPrompt))
        #expect(store.passwordFillState.isAwaitingChallenge)
        #expect(!store.keepsLiveScreenDuringTransientInactive)

        store.cancelPendingPasswordFillFlow(clearNotice: true)
        store.handleIncomingTextFocus(TextFocus(field: 5, isOneLine: true, isPassword: true, cursor: nil))
        #expect(store.isPasswordInputActive)
        #expect(!store.keepsLiveScreenDuringTransientInactive)

        store.passwordFillState.isAuthenticating = true
        let promptToken = store.faceIDLockController.beginExternalBiometricPrompt()
        store.passwordFillRuntime.externalPromptToken = promptToken
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.rootViewController = UIViewController()
            window.makeKeyAndVisible()
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)

            store.cancelPendingPasswordFillFlow(clearNotice: false)
            #expect(store.privacyCoverCoordinator.hasInstalledCover)
        }
    }

    private func makeConnectedStore(
        tokenStore: InMemoryPairingBiometricTokenStore,
        readBiometricState: @escaping MacUnlockBiometricAuthenticator.BiometricStateReader
    ) async throws -> AuditFixture {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let hostKey = NoisePrivateKey().publicKey
        #expect(tokenStore.enrollToken(forHostPublicKeyHex: hostKey.hexString))
        let record = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.20:51234"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 1000,
                biometricBinding: .currentSetToken(stateHash: readBiometricState())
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
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in .authenticated },
                readBiometricState: readBiometricState,
                tokenStore: tokenStore
            ),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForCondition { store.connectionState.isConnected }
        return AuditFixture(store: store, transport: transport, hostKeyHex: hostKey.hexString)
    }

    private func enableSystemPasswordFill(
        store: WorkspaceStore,
        transport: ScriptedHostUpdateTransport
    ) async throws {
        try await transport.enqueueControl(.macPrompt(.password))
        try await transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: true
        ))))
        try await waitForCondition { store.canOfferBiometricPasswordFill(for: .systemPrompt) }
    }

    private func completePasswordFill(
        store: WorkspaceStore,
        transport: ScriptedHostUpdateTransport,
        nonceByte: UInt8
    ) async throws {
        let fillID = try #require(await store.requestBiometricPasswordFill(target: .systemPrompt))
        let challenge = try PasswordFillChallengePayload(
            requestID: fillID,
            challengeID: UUID(),
            nonce: Data(repeating: nonceByte, count: PasswordFillChallengePayload.nonceByteCount),
            expiresAtUnixSeconds: 1_900_000_030,
            target: .systemPrompt
        )
        try await transport.enqueueControl(.passwordFill(.challenge(challenge)))
        try await waitForCondition {
            await transport.sentControlMessages.contains {
                if case let .passwordFill(.submitApproval(approval)) = $0 {
                    approval.requestID == fillID && approval.biometricOutcome == .authenticated
                } else {
                    false
                }
            }
        }
        try await transport.enqueueControl(
            .passwordFill(.result(PasswordFillResultPayload(requestID: fillID, status: .filled)))
        )
        try await waitForCondition { !store.passwordFillState.isInProgress }
    }

    private func waitForCondition(
        attempts: Int = 500,
        condition: @MainActor () async -> Bool
    ) async throws {
        for _ in 0 ..< attempts {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for ClientDeltaSecurityAuditTests condition")
    }
}

extension ClientDeltaSecurityAuditTests {
    @Test("Inline macPrompt strip enforces settling time and requires full visible text")
    func inlineMacPromptEnforcesSettlingAndFullText() async throws {
        let fixture = try await makeConnectedStore(
            tokenStore: InMemoryPairingBiometricTokenStore(),
            readBiometricState: { self.initialHash }
        )
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setMacActionBiometricPolicy(.off)

        let shortRequest = try makePromptRequest(title: "Camera Access", message: "Allow camera?", nonceByte: 0x73)
        store.applyApprovalControl(.approvalRequest(shortRequest))
        store.approveInline(shortRequest.id)
        await store.denyInline(shortRequest.id)
        try await Task.sleep(for: .milliseconds(30))
        #expect(await !fixture.transport.sentControlMessages.contains {
            if case let .approvalAnswer(answer) = $0 { answer.id == shortRequest.id } else { false }
        })

        let shortCard = try #require(store.approvalCard)
        let largeText = try await renderStripText(
            ApprovalStripView(store: store, card: shortCard).environment(\.dynamicTypeSize, .accessibility1)
        )
        #expect(largeText.contains("Review") && !largeText.contains("Don't Allow"), "\(largeText)")

        store.approvalStripAppeared(at: .now - .seconds(1))
        store.approveInline(shortRequest.id)
        try await waitForCondition {
            await fixture.transport.sentControlMessages.contains {
                if case let .approvalAnswer(answer) = $0 {
                    answer.id == shortRequest.id && answer.decision == .approved
                } else { false }
            }
        }

        let longMessage = String(repeating: "Allow installing a background network filter for all apps. ", count: 4)
        let longRequest = try makePromptRequest(
            title: "System Extension Permission Request",
            message: longMessage,
            nonceByte: 0x74
        )
        store.endApprovalsOfSession()
        store.applyApprovalControl(.approvalRequest(longRequest))
        let longCard = try #require(store.approvalCard)
        let longText = try await renderStripText(ApprovalStripView(store: store, card: longCard))
        #expect(longText.contains("Review") && !longText.contains("Don't Allow"), "\(longText)")
    }

    private func makePromptRequest(title: String, message: String, nonceByte: UInt8) throws -> ApprovalRequest {
        let prompt = try MacPromptApproval(
            prompt: .permission,
            title: title,
            message: message,
            allowLabel: "Allow",
            denyLabel: "Don't Allow"
        )
        return try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: nonceByte, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(prompt)
        )
    }

    private func renderStripText(_ view: some View) async throws -> String {
        try await recognizeRenderedLines(
            in: view,
            size: CGSize(width: 390, height: 180),
            style: .light
        ).map(\.text).joined(separator: " ")
    }
}
