import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import UserNotifications
@testable import VetroClient

@Suite("Client Prompt Push Notifications and Lock-Screen Actions", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientPromptNotificationTests {
    @Test("Notification category registers Allow, Don't Allow, and Show Mac actions and maps identifiers cleanly")
    func notificationCategoryAndActionMapping() throws {
        let categories = CloudAlertDelivery.makeNotificationCategories()
        let category = try #require(categories.first { $0.identifier == CloudAlert.notificationCategoryID })
        #expect(category.actions.map(\.identifier) == [
            CloudAlert.allowActionID,
            CloudAlert.denyActionID,
            CloudAlert.showMacActionID
        ])
        #expect(category.actions[0].options == [.foreground, .authenticationRequired])
        #expect(category.actions[1].options == [.foreground, .destructive, .authenticationRequired])
        #expect(category.actions[2].options == [.foreground])

        #expect(CloudAlertDelivery.alertAction(for: UNNotificationDefaultActionIdentifier) == .open)
        #expect(CloudAlertDelivery.alertAction(for: CloudAlert.showMacActionID) == .open)
        #expect(CloudAlertDelivery.alertAction(for: CloudAlert.allowActionID) == .allow)
        #expect(CloudAlertDelivery.alertAction(for: CloudAlert.denyActionID) == .deny)
        #expect(CloudAlertDelivery.alertAction(for: UNNotificationDismissActionIdentifier) == nil)
    }

    @Test("Notification decisions act only on the matching correlated request and ignore unrelated cards")
    func disconnectedAlertActionsCorrelateByAlertID() async throws {
        for action in [AlertAction.allow, .deny] {
            let env = try await makeNotificationStore()
            defer { Task { await env.store.disconnect(reason: "test complete") } }

            let alertID = UUID()
            let now = UInt64(Date.now.timeIntervalSince1970)
            let sealed = try sealAlert(id: alertID, now: now, env: env)

            await env.store.openAlert(sealed, atUnixSeconds: now, action: action)
            try await waitForClientCondition { env.store.connectionState.isConnected }

            let promptApproval = try MacPromptApproval(
                prompt: .permission,
                title: "“Terminal” would like to access files in your Desktop folder.",
                message: "Allow access to Desktop?",
                allowLabel: "Allow",
                denyLabel: "Don’t Allow"
            )
            let unrelated = try ApprovalRequest(
                id: UUID(),
                nonce: Data(repeating: 0x11, count: ApprovalRequest.nonceByteCount),
                secondsLeft: 60,
                subject: .macPrompt(promptApproval)
            )
            try await env.transport.enqueueControl(.approvalRequest(unrelated))
            try await waitForClientCondition { env.store.approvalCard?.id == unrelated.id }
            #expect(!env.store.isApprovalPanelOpen)
            #expect(await env.transport.sentControlMessages.allSatisfy {
                if case .approvalAnswer = $0 { false } else { true }
            })
            try await env.transport.enqueueControl(.approvalEnded(id: unrelated.id, .withdrawn))

            let matching = try ApprovalRequest(
                id: alertID,
                nonce: Data(repeating: 0x33, count: ApprovalRequest.nonceByteCount),
                secondsLeft: 60,
                subject: .macPrompt(promptApproval)
            )
            try await env.transport.enqueueControl(.approvalRequest(matching))

            if action == .allow {
                try await waitForClientCondition {
                    env.store.isApprovalPanelOpen && env.store.approvalCard?.id == matching.id
                }
            } else {
                let expectedDeny = try ApprovalAnswer(id: matching.id, nonce: matching.nonce, decision: .denied)
                try await waitForClientCondition {
                    await env.transport.sentControlMessages.contains(.approvalAnswer(expectedDeny))
                }
            }
        }
    }

    @Test("Disconnected password alert waits for matching prompt and requests systemPrompt regardless of order")
    func disconnectedPasswordAlertRequestsSystemPromptRegardlessOfOrder() async throws {
        for sendFillStateFirst in [true, false] {
            let env = try await makeNotificationStore(authenticateBiometrics: true)
            defer { Task { await env.store.disconnect(reason: "test complete") } }

            let alertID = UUID()
            let now = UInt64(Date.now.timeIntervalSince1970)
            let sealed = try sealAlert(id: alertID, now: now, env: env)

            await env.store.openAlert(sealed, atUnixSeconds: now, action: .allow)
            try await waitForClientCondition { env.store.connectionState.isConnected }

            let state = PasswordFillStatePayload(
                isEnabled: true,
                isConfigured: true,
                isSecureInputActive: true,
                activeAlertID: alertID
            )
            if sendFillStateFirst {
                try await env.transport.enqueueControl(.passwordFill(.state(state)))
                try await Task.sleep(for: .milliseconds(50))
                #expect(await env.transport.sentControlMessages.allSatisfy {
                    if case .passwordFill(.requestChallenge) = $0 { false } else { true }
                })
                try await env.transport.enqueueControl(.macPrompt(.password))
            } else {
                try await env.transport.enqueueControl(.macPrompt(.password))
                try await env.transport.enqueueControl(.passwordFill(.state(state)))
            }

            try await waitForClientCondition {
                let messages = await env.transport.sentControlMessages
                return messages.contains {
                    if case .passwordFill(.requestChallenge(_, .systemPrompt)) = $0 { true } else { false }
                }
            }
            #expect(await env.transport.sentControlMessages.allSatisfy {
                if case .passwordFill(.requestChallenge(_, .secureField)) = $0 { false } else { true }
            })
        }
    }

    @Test("Consecutive password windows rotate notice ID and reject stale local Deny")
    func consecutivePasswordWindowsRotateNoticeIDAndRejectStaleDeny() async throws {
        let env = try await makeNotificationStore()
        defer { Task { await env.store.disconnect(reason: "test complete") } }
        try await env.store.connect(to: env.record)
        try await waitForClientCondition { env.store.connectionState.isConnected }
        await deliverReadySurface(on: env)

        env.store.handleIncomingMacPrompt(.permission)
        let permissionNoticeID = try #require(env.store.sessionQuestion)
        env.store.handleIncomingMacPrompt(.password)
        let firstPasswordNoticeID = try #require(env.store.sessionQuestion)
        #expect(firstPasswordNoticeID != permissionNoticeID)

        env.store.handleIncomingMacPrompt(.password)
        let secondPasswordNoticeID = try #require(env.store.sessionQuestion)
        #expect(secondPasswordNoticeID != firstPasswordNoticeID)

        env.store.handleLocalSessionNoticeAction(.deny, questionID: permissionNoticeID)
        env.store.handleLocalSessionNoticeAction(.deny, questionID: firstPasswordNoticeID)
        await env.store.sendQueueTail?.value
        #expect(await sentEscapeEvents(on: env.transport).isEmpty)
    }

    @Test("Disconnected password Deny waits for surface readiness even with biometric fill disabled")
    func disconnectedPasswordDenyWaitsForSurfaceReadinessWithFillDisabled() async throws {
        let env = try await makeNotificationStore()
        defer { Task { await env.store.disconnect(reason: "test complete") } }

        let alertID = UUID()
        let now = UInt64(Date.now.timeIntervalSince1970)
        let sealed = try sealAlert(id: alertID, now: now, env: env)

        await env.store.openAlert(sealed, atUnixSeconds: now, action: .deny)
        try await waitForClientCondition { env.store.connectionState.isConnected }
        #expect(env.store.readyInputSurfaceRevision == nil)

        try await env.transport.enqueueControl(.macPrompt(.password))
        try await env.transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: false,
            isConfigured: false,
            isSecureInputActive: true,
            activeAlertID: alertID
        ))))
        try await waitForClientCondition {
            env.store.screenState.macPrompt == .password
                && env.store.passwordFillState.hostState?.activeAlertID == alertID
        }
        #expect(env.store.alerts.pendingAlertAction != nil)
        #expect(await sentEscapeEvents(on: env.transport).isEmpty)

        await deliverReadySurface(on: env)
        try await waitForClientCondition {
            await self.sentEscapeEvents(on: env.transport).count == 2
        }
        #expect(env.store.alerts.pendingAlertAction == nil)
    }

    @Test("Replacement password window before surface readiness invalidates pending remote Deny")
    func replacementPasswordWindowInvalidatesPendingRemoteDenyBeforeSurfaceReadiness() async throws {
        let env = try await makeNotificationStore()
        defer { Task { await env.store.disconnect(reason: "test complete") } }

        let alertID = UUID()
        let now = UInt64(Date.now.timeIntervalSince1970)
        let sealed = try sealAlert(id: alertID, now: now, env: env)

        await env.store.openAlert(sealed, atUnixSeconds: now, action: .deny)
        try await waitForClientCondition { env.store.connectionState.isConnected }

        try await env.transport.enqueueControl(.macPrompt(.password))
        try await env.transport.enqueueControl(.passwordFill(.state(PasswordFillStatePayload(
            isEnabled: false,
            isConfigured: false,
            isSecureInputActive: true,
            activeAlertID: alertID
        ))))
        try await waitForClientCondition {
            env.store.passwordFillState.hostState?.activeAlertID == alertID
        }

        // Replacement window arrives before surface readiness (even before fill state clears)
        env.store.handleIncomingMacPrompt(.password)
        #expect(env.store.passwordFillState.hostState?.activeAlertID == nil)
        #expect(env.store.alerts.pendingAlertAction == nil)

        await deliverReadySurface(on: env)
        await env.store.sendQueueTail?.value
        #expect(await sentEscapeEvents(on: env.transport).isEmpty)
    }

    @Test("MacPrompt denial waits for Mac confirmation before showing Denied result")
    func macPromptDenialWaitsForHostConfirmation() throws {
        let promptApproval = try MacPromptApproval(
            prompt: .permission,
            title: "Allow Desktop access?",
            message: "",
            allowLabel: "Allow",
            denyLabel: "Don’t Allow"
        )
        let request = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x55, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(promptApproval)
        )
        let now = ContinuousClock.now
        var deniedInbox = ApprovalInbox()
        deniedInbox.receive(request, at: now)
        let queuedDenied = deniedInbox.prepareAnswer(to: request.id, .denied, at: now)
        #expect(queuedDenied != nil)
        #expect(deniedInbox.shown?.result(on: "Studio Mac") == nil)
        let startedDenied = deniedInbox.startSending(request.id, at: now)
        #expect(startedDenied)
        #expect(deniedInbox.shown?.result(on: "Studio Mac") == nil)
        deniedInbox.receiveEnd(of: request.id, .denied)
        #expect(deniedInbox.shown?.result(on: "Studio Mac")?.title == "Denied")

        var changedInbox = ApprovalInbox()
        changedInbox.receive(request, at: now)
        let queuedChanged = changedInbox.prepareAnswer(to: request.id, .denied, at: now)
        #expect(queuedChanged != nil)
        let startedChanged = changedInbox.startSending(request.id, at: now)
        #expect(startedChanged)
        changedInbox.receiveEnd(of: request.id, .changed)
        #expect(changedInbox.shown?.result(on: "Studio Mac")?.title == "The Request Changed")
    }

    @Test("Local notification action tapped while App Lock covers Session runs after Face ID unlock")
    func localNotificationActionRetriesAfterAppLockUnlock() async throws {
        let env = try await makeNotificationStore(enableAppLock: true)
        defer { Task { await env.store.disconnect(reason: "test complete") } }
        try await env.store.connect(to: env.record)
        try await waitForClientCondition { env.store.connectionState.isConnected }

        let promptApproval = try MacPromptApproval(
            prompt: .permission,
            title: "Allow Desktop access?",
            message: "",
            allowLabel: "Allow",
            denyLabel: "Don’t Allow"
        )
        let request = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x77, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(promptApproval)
        )
        try await env.transport.enqueueControl(.approvalRequest(request))
        try await waitForClientCondition { env.store.approvalCard?.id == request.id }

        await env.store.handleScenePhaseChange(.background)
        #expect(env.store.faceIDLockController.shouldBlockVideoFrames)

        let notice = SessionNotice.request(questionID: request.id)
        #expect(SessionNotice.questionID(from: notice.content) == request.id)

        env.store.handleLocalSessionNoticeAction(.deny, questionID: request.id)
        #expect(await env.transport.sentControlMessages.allSatisfy {
            if case .approvalAnswer = $0 { false } else { true }
        })

        await env.store.handleScenePhaseChange(.active)
        #expect(await env.store.unlockWithFaceID())

        let expectedDeny = try ApprovalAnswer(id: request.id, nonce: request.nonce, decision: .denied)
        try await waitForClientCondition {
            await env.transport.sentControlMessages.contains(.approvalAnswer(expectedDeny))
        }
    }
}

private extension ClientPromptNotificationTests {
    struct NotificationStoreEnv {
        let mac: NoisePrivateKey
        let identities: ClientIdentityStore
        let transport: ScriptedHostUpdateTransport
        let store: WorkspaceStore
        let record: PairedHostRecord
    }

    func makeNotificationStore(
        authenticateBiometrics: Bool = false,
        enableAppLock: Bool = false
    ) async throws -> NotificationStoreEnv {
        let mac = NoisePrivateKey()
        let keychain = InMemoryClientKeychainBackend()
        let identities = ClientIdentityStore(backend: keychain)
        let transport = ScriptedHostUpdateTransport()
        let lockController = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        if enableAppLock {
            lockController.enableLock()
        }
        let authenticator = authenticateBiometrics
            ? MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in .authenticated },
                readBiometricState: { pairedBiometrics }
            )
            : MacUnlockBiometricAuthenticator()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: identities,
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: HardwareVideoRenderer(sink: DisplayFocusTestSink()),
            faceIDLockController: lockController,
            macUnlockAuthenticator: authenticator,
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: mac.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            biometricState: pairedBiometrics
        )
        try await store.hostStore.saveHost(record)
        store.alerts = ClientAlerts(preferences: InMemoryClientPreferenceBackend())
        store.alerts.timeToArrive = .milliseconds(250)
        await store.loadPairedHosts()
        store.markSurfaceLaunchHydratedAndDrainIfReady()
        return NotificationStoreEnv(
            mac: mac,
            identities: identities,
            transport: transport,
            store: store,
            record: record
        )
    }

    func sealAlert(id: UUID, now: UInt64, env: NotificationStoreEnv) throws -> Data {
        let identity = try env.identities.loadOrCreateStaticKey().key
        let seal = try ApprovalAlertSeal(host: env.mac, client: identity.publicKey)
        return try #require(seal.seal(ApprovalAlert(id: id, endsAtUnixSeconds: now + 60))).sealed
    }

    func deliverReadySurface(on env: NotificationStoreEnv) async {
        let display = DisplayDescriptor(id: 1, name: "Studio", width: 640, height: 360, scaleFactor: 2)
        guard let frames = try? TestVideoEncoderHelper.makeInitialSurfaceFrames(
            display: display,
            surfaceRevision: 1
        ) else {
            return
        }
        for frame in frames {
            await env.transport.enqueueInbound(frame)
        }
        env.store.updateWorkspaceFocus(true)
        try? await waitForClientCondition { env.store.readyInputSurfaceRevision == 1 }
    }

    func sentEscapeEvents(on transport: ScriptedHostUpdateTransport) async -> [InputEvent] {
        await transport.sentFrames.compactMap { frame -> InputEvent? in
            guard frame.channel == .input,
                  let input = try? SurfaceInput.decode(frame.payload),
                  case .key(scancode: MacKeycodeMap.escape, isDown: _, modifiers: []) = input.event
            else {
                return nil
            }
            return input.event
        }
    }
}
