import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import VetroClient

@MainActor
@Suite("A lower choice for actions on the Mac needs a person that a Pairing knows", .timeLimit(.minutes(1)))
struct PrivacyKnownPersonTests {
    @Test("A face that no Pairing knows takes no check of the Mac away [control:privacy-lower-known-person]")
    func newFaceKeepsTheChecks() async throws {
        let face = Mutex(Data("the face of the Pairing".utf8))
        let tokens = InMemoryPairingBiometricTokenStore()
        let port = ScriptedCheckPort()
        let store = try await privacyStore(
            with: privacyLock(port: port, isOn: false),
            people: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { face.withLock(\.self) },
                tokenStore: tokens
            )
        )
        let present = store.privacyChoice.with { $0.confirmsWindowButtons = true }
        #expect(await store.setPrivacy(present))
        let never = present.with { $0.actions = .off }
        let freeButtons = present.with { $0.confirmsWindowButtons = false }

        face.withLock { $0 = Data("a face that came later".utf8) }
        tokens.simulateBiometricSetChangedKeepingAttributeRow()
        #expect(await !store.setPrivacy(never))
        tokens.simulateBiometricChange()
        for lower in [never, freeButtons] {
            #expect(await !store.setPrivacy(lower))
        }
        #expect(port.prompts == 3 && store.privacyChoice == present)
        #expect(store.faceIDLockController.lastAuthOutcome == .failed(
            "First use Face ID or Touch ID for one action on Studio Mac. Then change this setting."
        ))

        face.withLock { $0 = Data("the face of the Pairing".utf8) }
        let mac = try #require(store.pairedHosts.first)
        #expect(tokens.enrollToken(forHostPublicKeyHex: mac.publicKeyHex))
        for lower in [never, PrivacyLevel.relaxed.choice] {
            #expect(await store.setPrivacy(lower))
            #expect(store.privacyChoice == lower)
        }
    }

    @Test("One Mac that knows a new face takes no check away from another Mac [control:privacy-lower-each-mac]")
    func eachMacMustKnowTheFace() async throws {
        let face = Mutex(Data("the face of the Pairing".utf8))
        let tokens = InMemoryPairingBiometricTokenStore()
        let store = try await privacyStore(
            with: privacyLock(port: ScriptedCheckPort(), isOn: false),
            people: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { face.withLock(\.self) },
                tokenStore: tokens
            )
        )
        let studio = try #require(store.pairedHosts.first)
        face.withLock { $0 = Data("a face that came later".utf8) }
        tokens.simulateBiometricSetChangedKeepingAttributeRow()
        let second = PairedHostRecord(
            hostName: "Second Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: studio.endpoints,
            pairedAtUnixSeconds: studio.pairedAtUnixSeconds,
            lastConnectedAtUnixSeconds: nil,
            biometricBinding: .legacyStateHash(face.withLock(\.self))
        )
        store.pairedHosts = [second, studio]
        let present = store.privacyChoice

        #expect(store.pairingBiometrics(of: second) == .same)
        #expect(await !store.setPrivacy(present.with { $0.actions = .off }))
        #expect(store.privacyChoice == present)
        #expect(store.faceIDLockController.lastAuthOutcome == .failed(
            "First use Face ID or Touch ID for one action on Studio Mac. Then change this setting."
        ))
    }

    @Test("After an update of iOS, the same face can still choose less [control:privacy-lower-after-update]")
    func updateOfTheSystemLocksNobodyOut() async throws {
        let state = Mutex(Data("before the update".utf8))
        let tokens = InMemoryPairingBiometricTokenStore()
        let store = try await privacyStore(
            with: privacyLock(port: ScriptedCheckPort(), isOn: false),
            people: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { state.withLock(\.self) },
                tokenStore: tokens
            )
        )
        state.withLock { $0 = Data("after the update".utf8) }
        #expect(try store.pairingBiometrics(of: #require(store.pairedHosts.first)) == .needsTokenVerification)

        #expect(await store.setPrivacy(store.privacyChoice.with { $0.actions = .off }))
        #expect(store.privacyChoice.actions == .off && tokens.verifyCount == 1)
        #expect(try store.pairingBiometrics(of: #require(store.pairedHosts.first)) == .same)
    }

    @Test("A lower cover, and a phone with no Mac, need only the check of the device [control:privacy-lower-cover]")
    func coverNeedsOnlyTheDevice() async throws {
        let store = try await privacyStore(with: privacyLock(port: ScriptedCheckPort(), isOn: false))
        for cover in [CoverStrength.plain, .strong] {
            #expect(await store.setPrivacy(store.privacyChoice.with { $0.cover = cover }))
            #expect(store.privacyChoice.cover == cover)
        }

        store.pairedHosts = []
        #expect(await store.setPrivacy(store.privacyChoice.with { $0.actions = .off }))
        #expect(store.privacyChoice.actions == .off)
    }
}

private extension PrivacyChoice {
    func with(_ edit: (inout PrivacyChoice) -> Void) -> PrivacyChoice {
        var next = self
        edit(&next)
        return next
    }
}
