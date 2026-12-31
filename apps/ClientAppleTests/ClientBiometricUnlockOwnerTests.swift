import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import VetroClient

private let pairAgain = "Pair this Mac again to unlock it from this iPhone. "
    + "This is necessary after a change to Face ID or Touch ID."

struct OtherBiometrics: Sendable {
    let paired: Data?
    let current: Data?
    let notice: String
}

extension ClientBiometricUnlockTests {
    @Test(
        "Unlock prompt ending while inactive stays visible until backgrounded [control:app-lock-after-prompt]",
        arguments: [BiometricUnlockClientOutcome.authenticated, .cancelled]
    )
    func promptThatEndsInactiveLocksTheApp(outcome: BiometricUnlockClientOutcome) async throws {
        let lock = FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        let gate = BiometricContinuationGate()
        let (store, transport) = try await makeConnectedStore(
            lockController: lock,
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in await gate.wait() },
                readBiometricState: { pairedBiometrics }
            )
        )
        try await startPrompt(store: store, transport: transport)
        await store.handleScenePhaseChange(.inactive)
        let generation = lock.lockGeneration
        #expect(!lock.isLocked)

        await gate.resume(with: outcome)
        await store.awaitPendingMacUnlockTaskForTesting()

        #expect(!lock.isLocked)
        #expect(!lock.isPrivacyBlanked)
        #expect(lock.lockGeneration == generation)
        #expect(store.privacyCoverCoordinator.hasInstalledCover == (outcome != .authenticated))
        #expect(await sentOutcomes(on: transport) == [outcome])

        await store.handleScenePhaseChange(.active)
        #expect(!lock.isLocked)
        #expect(!store.privacyCoverCoordinator.hasInstalledCover)

        await store.handleScenePhaseChange(.background)
        #expect(lock.isLocked)
        #expect(lock.isPrivacyBlanked)
        #expect(lock.lockGeneration == generation + 1)
        #expect(store.privacyCoverCoordinator.hasInstalledCover)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "An iPhone with other biometrics than at the Pairing asks for no unlock [control:unlock-pairing-biometrics]",
        arguments: [
            OtherBiometrics(paired: pairedBiometrics, current: Data("one more face".utf8), notice: pairAgain),
            OtherBiometrics(paired: nil, current: pairedBiometrics, notice: pairAgain),
            OtherBiometrics(paired: nil, current: nil, notice: pairAgain),
            OtherBiometrics(
                paired: pairedBiometrics,
                current: nil,
                notice: "Face ID is not ready on this device. Turn it on in the Settings app."
            )
        ]
    )
    func otherBiometricsAskForNoUnlock(biometrics: OtherBiometrics) async throws {
        let prompts = Mutex(0)
        let (store, transport) = try await makeConnectedStore(
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in
                    prompts.withLock { $0 += 1 }
                    return .authenticated
                },
                readBiometricState: { biometrics.current }
            ),
            biometricState: biometrics.paired
        )
        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }

        #expect(await store.requestBiometricMacUnlock() == nil)

        #expect(store.macUnlockState.noticeMessage?.key == biometrics.notice)
        #expect(store.macUnlockState.isFailureNotice)
        #expect(prompts.withLock { $0 } == 0)
        #expect(await !transport.sentControlMessages.contains {
            if case .requestUnlockChallenge = $0 { true } else { false }
        })
        await store.disconnect(reason: "test complete")
    }

    @Test("Each Pairing saves the biometrics of that moment [control:unlock-pairing-saves-biometrics]")
    func eachPairingSavesTheBiometrics() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let current = Mutex(pairedBiometrics)
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { current.withLock { $0 } }
            ),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in RecordingRouteTransport() }
        )
        let uri = try PairingPayload(
            hostPublicKey: NoisePrivateKey().publicKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.20:54321"],
            hostName: "Studio Mac"
        ).encodeURI()

        _ = try await store.pairWithQRURI(uri)
        let first = try await PairedHostStore(backend: keychain).loadHosts().map(\.biometricState)
        current.withLock { $0 = Data("one more face".utf8) }
        _ = try await store.pairWithQRURI(uri)
        let second = try await PairedHostStore(backend: keychain).loadHosts().map(\.biometricState)

        #expect(first == [pairedBiometrics])
        #expect(second == [Data("one more face".utf8)])
    }

    @Test(
        "An approval that waits goes away with the plan or the Session [control:unlock-waiting-approval]",
        arguments: [true, false]
    )
    func waitingApprovalGoesAway(planEnds: Bool) async throws {
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let (store, transport) = try await makeConnectedStore(
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in .authenticated },
                readBiometricState: { pairedBiometrics }
            ),
            billingClient: billing
        )
        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }
        let requestID = try #require(await store.requestBiometricMacUnlock())
        await transport.holdNextSend()
        let earlier = Task { await store.sendControlMessage(.ping(timestampMs: 11)) }
        try await waitForCondition { await transport.isHoldingSend }
        try await transport.enqueueControl(.unlockChallenge(makeChallenge(requestID: requestID, nonceByte: 0x31)))
        try await waitForCondition { store.macUnlockState.isAwaitingHostResult }

        billing.setVerifiedProductIDs(planEnds ? [] : [StoreKitProductID.personalYearly.rawValue])
        let end = Task {
            planEnds ? await store.refreshEntitlement() : await store.disconnect(reason: "test disconnect")
        }
        try await waitForCondition { !store.isEffectiveInputEnabled }
        await transport.releaseHeldSend()
        await earlier.value
        await end.value

        #expect(await transport.sentControlMessages.contains(.ping(timestampMs: 11)))
        #expect(await sentOutcomes(on: transport).isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("A plan that ends stops an open unlock prompt [control:unlock-plan-ends]")
    func planThatEndsStopsTheUnlock() async throws {
        let billing = CountingStoreKitClient()
        billing.setVerifiedProductIDs([StoreKitProductID.personalYearly.rawValue])
        let gate = BiometricContinuationGate()
        let (store, transport) = try await makeConnectedStore(
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in await gate.wait() },
                readBiometricState: { pairedBiometrics }
            ),
            billingClient: billing
        )
        try await startPrompt(store: store, transport: transport)
        let prompt = store.macUnlockRuntime.promptTask

        billing.setVerifiedProductIDs([])
        await store.refreshEntitlement()
        let isInProgressAfterThePlan = store.macUnlockState.isInProgress
        await gate.resume(with: .authenticated)
        await prompt?.value

        #expect(store.connectionState == .disconnected)
        #expect(!isInProgressAfterThePlan)
        #expect(await sentOutcomes(on: transport).isEmpty)
    }

    @Test("A Mac that opens during the prompt shows no failure on the phone [control:client-unlock-open-mac]")
    func macThatOpensDuringThePromptShowsNoFailure() async throws {
        let gate = BiometricContinuationGate()
        let (store, transport) = try await makeConnectedStore(
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in await gate.wait() },
                readBiometricState: { pairedBiometrics }
            )
        )
        try await startPrompt(store: store, transport: transport)
        let requestID = try #require(store.macUnlockState.activeRequestID)
        let prompt = store.macUnlockRuntime.promptTask

        try await transport.enqueueControl(.hostLockState(Self.unlockedHostState))
        try await waitForCondition { !store.macUnlockState.isInProgress }
        await gate.resume(with: .cancelled)
        await prompt?.value
        let token = store.activeSessionToken
        await store.handleIncomingUnlockResult(
            UnlockResultPayload(requestID: requestID, status: .refusedExpiredOrReplay),
            token: token
        )

        #expect(store.shownKinds.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    private func startPrompt(store: WorkspaceStore, transport: ScriptedHostUpdateTransport) async throws {
        try await transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { store.canOfferBiometricMacUnlock }
        let requestID = try #require(await store.requestBiometricMacUnlock())
        try await transport.enqueueControl(.unlockChallenge(makeChallenge(requestID: requestID, nonceByte: 0x21)))
        try await waitForCondition { store.macUnlockState.isAuthenticating }
    }

    private func sentOutcomes(on transport: ScriptedHostUpdateTransport) async -> [BiometricUnlockClientOutcome] {
        await transport.sentControlMessages.compactMap {
            if case let .submitUnlockApproval(approval) = $0 { approval.biometricOutcome } else { nil }
        }
    }
}
