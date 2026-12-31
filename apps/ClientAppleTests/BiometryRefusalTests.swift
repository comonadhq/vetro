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
}
