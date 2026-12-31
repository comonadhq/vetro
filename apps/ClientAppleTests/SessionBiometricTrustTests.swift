import CoreProtocol
import CryptoNoise
import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

@MainActor
private struct ConnectedTrustFixture {
    let store: WorkspaceStore
    let transport: ScriptedHostUpdateTransport
    let hostKeyHex: String
}

@Suite("Session Biometric Trust, Zero-Blanking AutoFill, and Inline Controls", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct SessionBiometricTrustTests {
    private let pairedBiometrics = Data("paired-face-v1".utf8)

    @Test("SessionBiometricTrust enforces ADR 0017 across all policies, lock generation, and persistence laws")
    func sessionTrustDecisionLaws() throws {
        var trust = SessionBiometricTrust()
        #expect(trust.policy == .oncePerSession)
        #expect(trust.decide(pairingBiometrics: .same, currentLockGeneration: 0) == .requireFreshPrompt)

        for policy in MacActionBiometricPolicy.allCases {
            trust.policy = policy
            #expect(trust.decide(pairingBiometrics: .needsTokenVerification, currentLockGeneration: 1) ==
                .requireFreshPrompt)
            for refused in [PairingBiometrics.changed, .unavailable, .neverSaved] {
                #expect(trust.decide(pairingBiometrics: refused, currentLockGeneration: 1) == .refused(refused))
            }
        }

        trust.policy = .oncePerSession
        trust.grant(lockGeneration: 1)
        #expect(trust.hasForegroundTrust(for: 1) && !trust.hasForegroundTrust(for: 2))
        #expect(trust.decide(pairingBiometrics: .same, currentLockGeneration: 1) == .proceedWithoutPrompt)
        #expect(trust.decide(pairingBiometrics: .same, currentLockGeneration: 2) == .requireFreshPrompt)

        trust.policy = .everyAction
        #expect(trust.decide(pairingBiometrics: .same, currentLockGeneration: 1) == .requireFreshPrompt)

        trust.policy = .off
        #expect(trust.decide(pairingBiometrics: .same, currentLockGeneration: 1) == .proceedWithoutPrompt)
        trust.revoke()
        #expect(trust.trustedLockGeneration == nil)

        let suiteName = "uk.co.comonad.vetro.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SessionBiometricTrust.load(from: defaults).policy == .oncePerSession)
        trust.policy = .everyAction
        trust.save(to: defaults)
        #expect(SessionBiometricTrust.load(from: defaults).policy == .everyAction)
        defaults.set("corrupt-value", forKey: SessionBiometricTrust.storageKey)
        #expect(SessionBiometricTrust.load(from: defaults).policy == .oncePerSession)
    }

    @Test("App Lock unlock covers foreground Mac actions with zero extra Face IDs while keeping ADR 0017 intact")
    func appLockUnlockCoversForegroundActionsAndKeepsBiometricChangeBlocked() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let fixture = try await makeConnectedStore(tokenStore: tokenStore)
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }

        #expect(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.background)
        #expect(store.faceIDLockController.isLocked)

        await store.handleScenePhaseChange(.active)
        #expect(await store.unlockWithFaceID())
        #expect(!store.needsBiometricCheckForMacAction)
        #expect(store.biometricDecisionForMacAction == .proceedWithoutPrompt)

        try await enableSystemPasswordFill(on: fixture)
        try await completePasswordFill(on: fixture, nonceByte: 0x41)
        #expect(tokenStore.verifyCount == 0)
        #expect(!store.faceIDLockController.isLocked && !store.faceIDLockController.isPrivacyBlanked)

        let promptApproval = try MacPromptApproval(
            prompt: .permission,
            title: "Camera Access",
            message: "Allow camera?",
            allowLabel: "Allow",
            denyLabel: "Don't Allow"
        )
        let request = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x52, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(promptApproval)
        )
        store.applyApprovalControl(.approvalRequest(request))
        store.approvalStripAppeared(at: .now - .seconds(1))
        store.approveInline(request.id)
        try await waitForCondition {
            await fixture.transport.sentControlMessages.contains {
                if case let .approvalAnswer(answer) = $0 {
                    answer.id == request.id && answer.decision == .approved
                } else {
                    false
                }
            }
        }
        #expect(!store.isApprovalPanelOpen && tokenStore.verifyCount == 0)

        tokenStore.simulateBiometricChange()
        #expect(!tokenStore.hasValidToken(forHostPublicKeyHex: fixture.hostKeyHex))
        #expect(store.biometricDecisionForMacAction == .refused(.changed))
        #expect(store.canOfferBiometricReconfirm)
        #expect(await store.requestBiometricPasswordFill(target: .systemPrompt) == nil)
        #expect(store.passwordFillState.isFailureNotice)
    }

    @Test("Once per Session without App Lock prompts once, never blanks live video, and resets on background")
    func oncePerSessionPromptsOnceAndResetsOnBackground() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let fixture = try await makeConnectedStore(tokenStore: tokenStore)
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }

        #expect(!store.faceIDLockController.isLockEnabled && store.needsBiometricCheckForMacAction)
        try await enableSystemPasswordFill(on: fixture)

        try await completePasswordFill(on: fixture, nonceByte: 0x11)
        await store.awaitPendingPasswordFillTaskForTesting()
        #expect(tokenStore.verifyCount == 1 && !store.needsBiometricCheckForMacAction)

        try await completePasswordFill(on: fixture, nonceByte: 0x22)
        #expect(tokenStore.verifyCount == 1)

        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(store.needsBiometricCheckForMacAction)
    }

    @Test("iOS AutoFill preserves password responder across transient inactive sync and delivers password")
    func autoFillTransientInactiveKeepsLiveScreenAndDeliversPassword() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        try await waitForCondition { store.readyInputSurfaceRevision != nil }
        #expect(store.faceIDLockController.enableLock())
        store.handleIncomingTextFocus(TextFocus(field: 9, isOneLine: true, isPassword: true, cursor: nil))
        #expect(store.isPasswordInputActive)

        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            let root = UIViewController()
            window.rootViewController = root
            let responder = PhysicalKeyboardResponderView(store: store)
            let field = PhonePasswordInputView(store: store)
            root.view.addSubview(responder)
            root.view.addSubview(field)
            window.makeKeyAndVisible()

            responder.syncFirstResponder(shouldCaptureFocus: true, mode: store.keyboardResponderMode)
            #expect(field.isFirstResponder)

            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            responder.syncFirstResponder(shouldCaptureFocus: false, mode: store.keyboardResponderMode)
            #expect(!store.faceIDLockController.isLocked && !store.faceIDLockController.isPrivacyBlanked)
            #expect(!store.privacyCoverCoordinator.hasInstalledCover && field.isFirstResponder)

            field.text = "AutoFilled-1Pass!"
            field.sendActions(for: .editingChanged)
            #expect(field.text?.isEmpty == true && store.screenState.passwordSentCount == 1)
            try await waitForCondition {
                await transport.sentInputEvents.contains(.typedText("AutoFilled-1Pass!"))
            }

            _ = store.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            responder.syncFirstResponder(shouldCaptureFocus: false, mode: store.keyboardResponderMode)
            #expect(store.faceIDLockController.isLocked && !field.isFirstResponder)
            #expect(!store.typePasswordOnPhone([.type("BlockedWhileLocked!")]))
        }
    }

    @Test("Inline approvals allow only macPrompt dialogs and password dock hides duplicate macPrompt banner")
    func inlineApprovalScopeAndDuplicateBannerSuppression() async throws {
        let fixture = try await makeConnectedStore(tokenStore: InMemoryPairingBiometricTokenStore())
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setMacActionBiometricPolicy(.off)

        let commandRequest = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x33, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .agentCommand(AgentCommand(folder: "/Users/alex", command: "rm -rf build"))
        )
        store.applyApprovalControl(.approvalRequest(commandRequest))
        store.approveInline(commandRequest.id)
        await store.denyInline(commandRequest.id)
        #expect(await !fixture.transport.sentControlMessages.contains {
            if case .approvalAnswer = $0 { true } else { false }
        })
        store.endApprovalsOfSession()

        let promptRequest = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x44, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(MacPromptApproval(
                prompt: .permission,
                title: "Screen Recording",
                message: "Allow app?",
                allowLabel: "Allow",
                denyLabel: "Don't Allow"
            ))
        )
        store.applyApprovalControl(.approvalRequest(promptRequest))
        store.approvalStripAppeared(at: .now - .seconds(1))
        await store.denyInline(promptRequest.id)
        try await waitForCondition {
            await fixture.transport.sentControlMessages.contains {
                if case let .approvalAnswer(answer) = $0 {
                    answer.id == promptRequest.id && answer.decision == .denied
                } else {
                    false
                }
            }
        }
        store.endApprovalsOfSession()

        try await fixture.transport.enqueueControl(.macPrompt(.touchID))
        try await fixture.transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: false
        ))))
        try await waitForCondition { store.visibleMacPrompt == .touchID }
        #expect(store.openMessages.contains { $0.id.kind == .macPrompt })

        store.handleIncomingTextFocus(TextFocus(field: 15, isOneLine: true, isPassword: true, cursor: nil))
        #expect(store.isPasswordInputActive)
        #expect(!store.openMessages.contains { $0.id.kind == .macPrompt })
    }
}

extension SessionBiometricTrustTests {
    @Test("Deferred App Lock unlock on active grants foreground trust for the next Mac action")
    func deferredAppLockUnlockCoversNextMacAction() async throws {
        let authPort = GatedBiometricAuthPort()
        let lockController = FaceIDLockController(
            authPort: authPort,
            preferences: InMemoryClientPreferenceBackend()
        )
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let fixture = try await makeConnectedStore(tokenStore: tokenStore, lockController: lockController)
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }

        #expect(lockController.enableLock())
        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(lockController.isLocked)

        let unlockTask = Task { @MainActor in await store.unlockWithFaceID() }
        await authPort.waitUntilPromptStarted()
        await store.handleScenePhaseChange(.inactive)
        await authPort.resolvePrompt(with: .authenticated)
        #expect(await unlockTask.value == false)

        await store.handleScenePhaseChange(.active)
        #expect(!lockController.isLocked && !store.needsBiometricCheckForMacAction)
        try await enableSystemPasswordFill(on: fixture)
        try await completePasswordFill(on: fixture, nonceByte: 0x77)
        #expect(tokenStore.verifyCount == 0)
    }

    @Test("Ask biometric check keeps screen clear while inactive and background clears Ask freshness")
    func askBiometricOverlayAndFreshnessBoundary() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let fixture = try await makeConnectedStore(tokenStore: tokenStore)
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.grantForegroundBiometricTrust()
        store.startAsk("press Save")
        try await waitForCondition { store.ask.id != nil && store.ask.checkTask == nil }
        #expect(store.ask.checkedAt == nil)

        let step = try AskStep(app: "Notes", target: .sample("Save"), action: .press, isFoundByAI: false)
        let stepRequest = try ApprovalRequest.sample(subject: .askStep(step))
        #expect(!store.isAskCheckFresh(for: stepRequest))

        store.ask.checkedAt = .now
        #expect(store.isAskCheckFresh(for: stepRequest))
        await store.handleScenePhaseChange(.background)
        #expect(store.ask.checkedAt == nil)
        #expect(!store.isAskCheckFresh(for: stepRequest))
        await store.handleScenePhaseChange(.active)

        store.ask.isCheckingPerson = true
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.rootViewController = UIViewController()
            window.makeKeyAndVisible()
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(!store.privacyCoverCoordinator.hasInstalledCover)
        }
        store.ask.isCheckingPerson = false
    }

    @Test("Inline macPrompt strip renders real dialog buttons and Details without opening panel")
    func inlineMacPromptStripRendersActionButtons() async throws {
        let fixture = try await makeConnectedStore(tokenStore: InMemoryPairingBiometricTokenStore())
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.grantForegroundBiometricTrust()

        let request = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x66, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(MacPromptApproval(
                prompt: .permission,
                title: "Screen Recording",
                message: "Terminal wants to record your screen.",
                allowLabel: "Allow",
                denyLabel: "Don't Allow"
            ))
        )
        store.applyApprovalControl(.approvalRequest(request))
        let card = try #require(store.approvalCard)

        let text = try await recognizeRenderedLines(
            in: ApprovalStripView(store: store, card: card),
            size: CGSize(width: 390, height: 180),
            style: .light
        ).map(\.text).joined(separator: " ")

        #expect(text.contains("Screen Recording"), "\(text)")
        #expect(text.contains("Details"), "\(text)")
        #expect(text.contains("Allow"), "\(text)")
        #expect(text.contains("Don't Allow"), "\(text)")
    }
}

private extension SessionBiometricTrustTests {
    func enableSystemPasswordFill(on fixture: ConnectedTrustFixture) async throws {
        try await fixture.transport.enqueueControl(.macPrompt(.password))
        try await fixture.transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: true,
            isConfigured: true,
            isSecureInputActive: true
        ))))
        try await waitForCondition { fixture.store.canOfferBiometricPasswordFill(for: .systemPrompt) }
    }

    func completePasswordFill(on fixture: ConnectedTrustFixture, nonceByte: UInt8) async throws {
        let fillID = try #require(await fixture.store.requestBiometricPasswordFill(target: .systemPrompt))
        let challenge = try PasswordFillChallengePayload(
            requestID: fillID,
            challengeID: UUID(),
            nonce: Data(repeating: nonceByte, count: PasswordFillChallengePayload.nonceByteCount),
            expiresAtUnixSeconds: 1_900_000_030,
            target: .systemPrompt
        )
        try await fixture.transport.enqueueControl(.passwordFill(.challenge(challenge)))
        try await waitForCondition {
            await fixture.transport.sentControlMessages.contains {
                if case let .passwordFill(.submitApproval(approval)) = $0 {
                    approval.requestID == fillID && approval.biometricOutcome == .authenticated
                } else {
                    false
                }
            }
        }
        try await fixture.transport.enqueueControl(
            .passwordFill(.result(PasswordFillResultPayload(requestID: fillID, status: .filled)))
        )
        try await waitForCondition { !fixture.store.passwordFillState.isInProgress }
    }

    func makeConnectedStore(
        tokenStore: InMemoryPairingBiometricTokenStore,
        lockController: FaceIDLockController? = nil,
        readBiometricState: MacUnlockBiometricAuthenticator.BiometricStateReader? = nil
    ) async throws -> ConnectedTrustFixture {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let hostKey = NoisePrivateKey().publicKey
        #expect(tokenStore.enrollToken(forHostPublicKeyHex: hostKey.hexString))
        let defaultHash = readBiometricState?() ?? pairedBiometrics
        let record = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.20:51234"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 1000,
                biometricBinding: .currentSetToken(stateHash: defaultHash)
            )
        )
        let transport = ScriptedHostUpdateTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: lockController ?? FaceIDLockController(
                authPort: CountingPrivacyAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in .authenticated },
                readBiometricState: readBiometricState ?? { defaultHash },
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
        return ConnectedTrustFixture(store: store, transport: transport, hostKeyHex: hostKey.hexString)
    }

    func waitForCondition(
        attempts: Int = 500,
        condition: @MainActor () async -> Bool
    ) async throws {
        for _ in 0 ..< attempts {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for SessionBiometricTrustTests condition")
    }
}
