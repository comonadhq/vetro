import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("Client iPhone Biometric Lock Screen Unlock", .serialized)
@MainActor
struct ClientBiometricUnlockTests {
    @Test(
        "iPhone runs fresh biometrics separate from FaceIDLockController [control:client-biometric-unlock]"
    )
    func iPhoneBiometricUnlockEndToEndFlow() async throws {
        let privacyAuth = CountingPrivacyAuthPort()
        let lockController = FaceIDLockController(authPort: privacyAuth, preferences: InMemoryClientPreferenceBackend())
        let biometricCalls = Mutex<[String]>([])
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { reason in
                biometricCalls.withLock { $0.append(reason) }
                return .authenticated
            }
        )
        let (store, transport) = try await makeConnectedStore(
            lockController: lockController,
            authenticator: authenticator
        )
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        #expect(!store.canOfferBiometricMacUnlock)
        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        let requestID = try #require(await store.requestBiometricMacUnlock())
        try await waitForCondition {
            await transport.sentControlMessages.contains(.requestUnlockChallenge(requestID: requestID))
        }
        #expect(store.macUnlockState.isAwaitingChallenge)

        let challengeID = UUID()
        let nonce = Data((0 ..< 32).map { UInt8($0) })
        let challenge = try UnlockChallengePayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: 1_900_000_030
        )
        try await transport.enqueueControl(.unlockChallenge(challenge))

        let expectedApproval = try UnlockApprovalPayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            biometricOutcome: .authenticated
        )
        try await waitForCondition {
            await transport.sentControlMessages.contains(.submitUnlockApproval(expectedApproval))
        }
        #expect(privacyAuth.callCount() == 0)
        #expect(biometricCalls.withLock(\.count) == 1)
        #expect(store.macUnlockState.isAwaitingHostResult)

        try await transport.enqueueControl(.unlockResult(UnlockResultPayload(requestID: requestID, status: .unlocked)))
        try await waitForCondition { store.macUnlockState.hostLockState?.isScreenLocked == false }
        #expect(!store.canOfferBiometricMacUnlock)
        #expect(!store.macUnlockState.isInProgress)
        #expect(store.macUnlockState.noticeMessage != nil)
        #expect(await transport.sentControlMessages.contains(.requestKeyframe))
    }

    @Test("Cancelled, failed, or unavailable biometry sends exact outcome to Host so challenge is consumed")
    func biometryFailureOutcomesReportToHost() async throws {
        for expectedOutcome in [BiometricUnlockClientOutcome.cancelled, .failed, .unavailable] {
            let authenticator = MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in expectedOutcome }
            )
            let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
            defer { Task { await store.disconnect(reason: "test cleanup") } }

            try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
            try await waitForCondition { store.canOfferBiometricMacUnlock }

            let requestID = try #require(await store.requestBiometricMacUnlock())
            let challengeID = UUID()
            let nonce = Data(repeating: 0x3C, count: 32)
            let challenge = try UnlockChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_900_000_030
            )
            try await transport.enqueueControl(.unlockChallenge(challenge))

            let expectedApproval = try UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: expectedOutcome
            )
            try await waitForCondition {
                await transport.sentControlMessages.contains(.submitUnlockApproval(expectedApproval))
            }

            try await transport.enqueueControl(
                .unlockResult(UnlockResultPayload(requestID: requestID, status: .refusedBiometryFailed))
            )
            try await waitForCondition { !store.macUnlockState.isInProgress }
            #expect(store.macUnlockState.noticeMessage != nil)
        }
    }

    @Test("iPad idiom hides and refuses Mac unlock with 0 biometric prompts and 0 wire requests")
    func iPadIdiomRefusesAndHidesUnlock() async throws {
        let promptCount = Mutex<Int>(0)
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { false },
            evaluateBiometrics: { _ in
                promptCount.withLock { $0 += 1 }
                return .authenticated
            }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.macUnlockState.hostLockState?.isScreenLocked == true }

        #expect(!store.canOfferBiometricMacUnlock)
        #expect(await store.requestBiometricMacUnlock() == nil)
        let sentCount = await transport.sentControlMessages.count
        let directApproval = try await authenticator.buildApproval(
            for: UnlockChallengePayload(
                requestID: UUID(),
                challengeID: UUID(),
                nonce: Data(repeating: 0x11, count: 32),
                expiresAtUnixSeconds: 1_900_000_030
            ),
            hostName: "Studio Mac"
        )
        #expect(directApproval == nil)
        #expect(promptCount.withLock { $0 } == 0)
        #expect(await transport.sentControlMessages.count == sentCount)
    }

    @Test("App Lock stays isolated from Mac unlock and backgrounding cancels pending unlock safely")
    func appLockIsolationAndBackgroundCancellation() async throws {
        let privacyAuth = CountingPrivacyAuthPort()
        let prefs = InMemoryClientPreferenceBackend()
        let lockController = FaceIDLockController(authPort: privacyAuth, preferences: prefs)
        #expect(lockController.enableLock())

        let gate = BiometricContinuationGate()
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in await gate.wait() }
        )
        let (store, transport) = try await makeConnectedStore(
            lockController: lockController,
            authenticator: authenticator
        )
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        let requestID = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockChallenge(makeChallenge(requestID: requestID, nonceByte: 0x44)))
        try await waitForCondition { store.macUnlockState.isAuthenticating }

        await store.handleScenePhaseChange(.inactive)
        #expect(!lockController.isLocked)
        #expect(!lockController.shouldBlockVideoFrames)

        await store.handleScenePhaseChange(.background)
        #expect(lockController.isLocked)
        #expect(lockController.shouldBlockVideoFrames)
        #expect(!store.canOfferBiometricMacUnlock)

        await gate.resume(with: .authenticated)
        await store.awaitPendingMacUnlockTaskForTesting()

        let sent = await transport.sentControlMessages
        let sentAuthenticated = sent.contains { message in
            if case let .submitUnlockApproval(approval) = message {
                return approval.biometricOutcome == .authenticated
            }
            return false
        }
        #expect(!sentAuthenticated)
        #expect(privacyAuth.callCount() == 0)
    }

    @Test("All UnlockActionStatus cases map to non-empty localized user notices")
    func allUnlockStatusesHaveLocalizedNotices() {
        for status in UnlockActionStatus.allCases {
            let text = String(localized: WorkspaceStore.macUnlockNotice(for: status))
            #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @Test("Failed unlock notice displays before locked-Mac banner and dismiss restores retry")
    func failedUnlockNoticeTakesPriorityOverLockedBanner() async throws {
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in .authenticated }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }
        #expect(store.macUnlockBannerPresentation == .prompt)

        for status in [
            UnlockActionStatus.failedUnlockDidNotClear,
            .refusedRateLimited,
            .refusedBiometryFailed,
            .refusedExpiredOrReplay
        ] {
            let requestID = try #require(await store.requestBiometricMacUnlock())
            try await transport.enqueueControl(.unlockResult(UnlockResultPayload(requestID: requestID, status: status)))
            try await waitForCondition { store.macUnlockState.noticeMessage != nil }
            #expect(store.canOfferBiometricMacUnlock)
            if case let .notice(message, isFailure) = store.macUnlockBannerPresentation {
                #expect(String(localized: message) == String(localized: WorkspaceStore.macUnlockNotice(for: status)))
                #expect(isFailure)
            } else {
                Issue.record("Expected failure notice banner before locked-Mac prompt for \(status)")
            }
            store.dismissMacUnlockNotice()
            #expect(store.macUnlockBannerPresentation == .prompt)
        }
    }

    @Test("Lock state transitions clear stale unlock notices without hiding success")
    func lockTransitionsClearStaleUnlockNotices() async throws {
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in .authenticated }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        let failReq = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockResult(UnlockResultPayload(
            requestID: failReq,
            status: .failedUnlockDidNotClear
        )))
        try await waitForCondition { store.macUnlockState.isFailureNotice }
        try await transport.enqueueControl(.hostLockState(Self.unlockedHostState))
        try await waitForCondition { store.macUnlockState.hostLockState?.isScreenLocked == false }
        #expect(store.macUnlockBannerPresentation == .none)

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }
        let okReq = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockResult(UnlockResultPayload(requestID: okReq, status: .unlocked)))
        try await waitForCondition { store.macUnlockState.hostLockState?.isScreenLocked == false }
        try await transport.enqueueControl(.hostLockState(Self.unlockedHostState))
        if case let .notice(message, isFailure) = store.macUnlockBannerPresentation {
            #expect(String(localized: message) == String(localized: WorkspaceStore.macUnlockNotice(for: .unlocked)))
            #expect(!isFailure)
        } else {
            Issue.record("Expected unlocked success notice to remain visible after hostLockState(false)")
        }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.macUnlockState.hostLockState?.isScreenLocked == true }
        #expect(store.macUnlockBannerPresentation == .prompt)
    }
}

extension ClientBiometricUnlockTests {
    @Test("Stale cancelled biometric prompt does not cancel a replacement unlock flow")
    func staleCancelledPromptDoesNotCancelReplacementFlow() async throws {
        let firstGate = BiometricContinuationGate()
        let secondGate = BiometricContinuationGate()
        let callIndex = Mutex<Int>(0)
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in
                let idx = callIndex.withLock { n -> Int in n += 1
                    return n
                }
                return idx == 1 ? await firstGate.wait() : await secondGate.wait()
            }
        )
        let (store, transport) = try await makeConnectedStore(authenticator: authenticator)
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        let req1 = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockChallenge(makeChallenge(requestID: req1, nonceByte: 0x51)))
        try await waitForCondition { store.macUnlockState.isAuthenticating }

        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        let req2 = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockChallenge(makeChallenge(requestID: req2, nonceByte: 0x52)))
        try await waitForCondition {
            store.macUnlockState.activeRequestID == req2 && store.macUnlockState.isAuthenticating
        }

        await firstGate.resume(with: .authenticated)
        for _ in 0 ..< 5 { await Task.yield() }
        #expect(store.macUnlockState.activeRequestID == req2)
        #expect(store.macUnlockState.isAuthenticating)

        await secondGate.resume(with: .authenticated)
        try await waitForCondition { store.macUnlockState.isAwaitingHostResult }
        let sent = await transport.sentControlMessages
        let sentReq2Approved = sent.contains {
            if case let .submitUnlockApproval(a) = $0 {
                return a.requestID == req2 && a.biometricOutcome == .authenticated
            }
            return false
        }
        let sentReq1 = sent.contains {
            if case let .submitUnlockApproval(a) = $0 { return a.requestID == req1 }
            return false
        }
        #expect(sentReq2Approved)
        #expect(!sentReq1)
    }

    @Test("Duplicate inactive callbacks during Face ID prompt do not lock App Lock or cancel Mac unlock")
    func duplicateInactiveDuringFaceIDPromptDoesNotLockOrCancel() async throws {
        let lockController = FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lockController.enableLock())
        let gate = BiometricContinuationGate()
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in await gate.wait() }
        )
        let (store, transport) = try await makeConnectedStore(
            lockController: lockController,
            authenticator: authenticator
        )
        defer { Task { await store.disconnect(reason: "test cleanup") } }

        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        let requestID = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockChallenge(makeChallenge(requestID: requestID, nonceByte: 0x61)))
        try await waitForCondition { store.macUnlockState.isAuthenticating }

        await store.handleScenePhaseChange(.inactive)
        await store.handleScenePhaseChange(.inactive)
        #expect(!lockController.isLocked)
        #expect(!lockController.shouldBlockVideoFrames)
        #expect(store.macUnlockState.isAuthenticating)

        await gate.resume(with: .authenticated)
        try await waitForCondition { store.macUnlockState.isAwaitingHostResult }
        await store.handleScenePhaseChange(.active)
        #expect(!lockController.isLocked)
        let sent = await transport.sentControlMessages
        let approved = sent.contains {
            if case let .submitUnlockApproval(a) = $0 {
                return a.requestID == requestID && a.biometricOutcome == .authenticated
            }
            return false
        }
        #expect(approved)
    }
}

private extension ClientBiometricUnlockTests {
    static let lockedHostState = HostLockStatePayload(
        isScreenLocked: true, isRemoteUnlockEnabled: true, isRemoteUnlockConfigured: true
    )
    static let unlockedHostState = HostLockStatePayload(
        isScreenLocked: false, isRemoteUnlockEnabled: true, isRemoteUnlockConfigured: true
    )

    func makeChallenge(requestID: UUID, nonceByte: UInt8) throws -> UnlockChallengePayload {
        try UnlockChallengePayload(
            requestID: requestID,
            challengeID: UUID(),
            nonce: Data(repeating: nonceByte, count: 32),
            expiresAtUnixSeconds: 1_900_000_030
        )
    }

    func makeConnectedStore(
        lockController: FaceIDLockController? = nil,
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
                lastConnectedAtUnixSeconds: 1000
            )
        )
        let transport = ScriptedHostUpdateTransport()
        let resolvedLock = lockController ?? FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            faceIDLockController: resolvedLock,
            macUnlockAuthenticator: authenticator,
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    func waitForCondition(
        attempts: Int = 100,
        condition: @MainActor () async -> Bool
    ) async throws {
        for _ in 0 ..< attempts {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for ClientBiometricUnlockTests condition")
    }
}

private final class CountingPrivacyAuthPort: BiometricAuthPort {
    private let calls = Mutex<Int>(0)

    func callCount() -> Int {
        calls.withLock { $0 }
    }

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        calls.withLock { $0 += 1 }
        return .authenticated
    }
}

private actor BiometricContinuationGate {
    private var continuation: CheckedContinuation<BiometricUnlockClientOutcome, Never>?
    private var pendingOutcome: BiometricUnlockClientOutcome?

    func wait() async -> BiometricUnlockClientOutcome {
        if let pendingOutcome {
            self.pendingOutcome = nil
            return pendingOutcome
        }
        return await withCheckedContinuation { cont in
            continuation = cont
        }
    }

    func resume(with outcome: BiometricUnlockClientOutcome) {
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: outcome)
        } else {
            pendingOutcome = outcome
        }
    }
}
