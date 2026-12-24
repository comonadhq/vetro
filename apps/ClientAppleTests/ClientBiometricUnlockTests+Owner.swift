import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test(
        "An unlock prompt that ends in an inactive app locks Vetro at once [control:app-lock-after-prompt]",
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
                evaluateBiometrics: { _ in await gate.wait() }
            )
        )
        try await startPrompt(store: store, transport: transport)
        await store.handleScenePhaseChange(.inactive)
        let generation = lock.lockGeneration
        #expect(!lock.isLocked)

        await gate.resume(with: outcome)
        await store.awaitPendingMacUnlockTaskForTesting()

        #expect(lock.isLocked)
        #expect(lock.isPrivacyBlanked)
        #expect(lock.lockGeneration == generation + 1)
        #expect(store.privacyCoverCoordinator.hasInstalledCover)
        #expect(await sentOutcomes(on: transport) == [outcome])

        await store.handleScenePhaseChange(.active)
        #expect(lock.isLocked == (outcome != .authenticated))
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
                evaluateBiometrics: { _ in await gate.wait() }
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

        #expect(store.activeHostAccessLevel == .readOnlyDueToTierLimit)
        #expect(!isInProgressAfterThePlan)
        #expect(await sentOutcomes(on: transport) == [.cancelled])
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
