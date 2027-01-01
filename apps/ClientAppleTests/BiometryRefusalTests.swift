import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import VetroClient

@MainActor
@Suite("A changed Face ID gives one answer in each place", .serialized, .timeLimit(.minutes(1)))
struct BiometryRefusalTests {
    @Test("Only a set that changed says that it changed, and each way names its step [control:biometry-refusal-words]")
    func wordsFitTheState() {
        for way in BiometryRepair.allCases {
            for state in [PairingBiometrics.same, .needsTokenVerification, .unavailable] {
                #expect(way.text(after: state, macName: "Studio Mac") == nil)
            }
            let changed = way.text(after: .changed, macName: "Studio Mac").map { String(localized: $0) } ?? ""
            let neverSaved = way.text(after: .neverSaved, macName: "Studio Mac").map { String(localized: $0) } ?? ""
            #expect(changed.contains("changed") && !neverSaved.contains("changed"))
            for text in [changed, neverSaved] {
                #expect(text.contains("Studio Mac"))
                #expect(text.contains("again") == (way == .pairAgain), "\(text)")
                #expect(text.contains("onfirm") == (way != .pairAgain), "\(text)")
                #expect(text.contains("Unlock") == (way == .confirmAfterUnlock), "\(text)")
            }
        }
    }

    @Test("A Mac that can confirm never sends the person to a new Pairing [control:biometry-refusal-way]")
    func macThatCanConfirmNeedsNoPairing() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        #expect(store.biometryRepair == .pairAgain)
        try await store.connect(to: phone.studio)
        try await phone.wait("the Session") { store.connectionState.isConnected }
        #expect(store.biometryRepair == .confirmOnMac)
        store.macUnlockState.hostLockState = HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: true,
            isRemoteUnlockConfigured: true
        )
        #expect(store.biometryRepair == .confirmAfterUnlock)
        await phone.stop()
    }

    @Test("A stopped Ask and a stopped window tap offer the confirmation [control:biometry-refusal-button]")
    func stoppedActionsOfferTheConfirmation() async throws {
        let store = try await Self.phoneWithANewFace()
        store.ask.id = UUID()
        store.ask.problem = store.biometryRefusal
        func strip() async throws -> String {
            try await recognizeRenderedLines(
                in: AskStripView(store: store, ask: store.ask),
                size: CGSize(width: 390, height: 260),
                style: .light
            ).map(\.text).joined(separator: " ")
        }
        #expect(try await strip().contains("Confirm on Mac"))
        store.ask.problem = nil
        #expect(try await !strip().contains("Confirm on Mac"))
        await store.disconnect(reason: "test complete")
    }

    @Test("A refused lower choice offers the confirmation on its page [control:biometry-refusal-privacy]")
    func refusedLowerChoiceOffersTheConfirmation() async throws {
        let store = try await Self.phoneWithANewFace()
        let refusal = try #require(store.biometryRefusal)
        func page(isRefused: Bool) async throws -> String {
            let start = ContinuousClock.now
            return try await recognizeRenderedLines(
                in: PrivacySettingsView(store: store),
                size: CGSize(width: 390, height: 1400),
                style: .light,
                waitUntil: {
                    if isRefused { store.faceIDLockController.refuse(refusal) }
                    return start.duration(to: .now) > .milliseconds(200)
                }
            ).map(\.text).joined(separator: " ")
        }
        #expect(try await !page(isRefused: false).contains("Confirm on Mac"))
        #expect(try await page(isRefused: true).contains("Confirm on Mac"))
        await store.disconnect(reason: "test complete")
    }

    @Test("An open request follows the lock of the Mac with its next step [control:biometry-refusal-lock]")
    func openRequestFollowsTheLock() async throws {
        let store = try await Self.phoneWithANewFace()
        let token = store.activeSessionToken
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        store.openApproval(request.id)
        store.approvalPanelAppeared()
        #expect(store.approvals.problem == BiometryRepair.confirmOnMac.text(after: .changed, macName: "Studio Mac"))
        for isLocked in [true, false] {
            store.handleIncomingHostLockState(
                HostLockStatePayload(
                    isScreenLocked: isLocked,
                    isRemoteUnlockEnabled: true,
                    isRemoteUnlockConfigured: true
                ),
                token: token
            )
            store.handleIncomingInputBlock(isLocked ? .screenLocked : nil)
            let step = isLocked ? BiometryRepair.confirmAfterUnlock : .confirmOnMac
            #expect(store.approvals.problem == step.text(after: .changed, macName: "Studio Mac"), "\(isLocked)")
        }
        await store.disconnect(reason: "test complete")
    }

    private static func phoneWithANewFace() async throws -> WorkspaceStore {
        try await ClientBiometricReconfirmTests().makeConnectedReconfirmStore(
            hostKey: NoisePrivateKey().publicKey,
            binding: .currentSetToken(stateHash: nil),
            tokenStore: InMemoryPairingBiometricTokenStore(),
            readBiometricState: { Data("one more face".utf8) }
        ).0
    }
}
