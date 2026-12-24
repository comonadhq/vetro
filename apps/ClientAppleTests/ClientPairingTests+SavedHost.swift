import CryptoNoise
import Foundation
import Testing
@testable import VetroClient

extension ClientPairingTests {
    @Test("Saving a known Host keeps its first pairing time and its group, and takes the new routes")
    func savingAKnownHostKeepsItsFirstPairingTimeAndGroup() async throws {
        let store = PairedHostStore(backend: FakeClientKeychainBackend())
        let key = NoisePrivateKey().publicKey.hexString
        try await store.saveHost(PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: key,
            endpoints: [studioTailnetEndpoint],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            groupID: "desk"
        ))

        let saved = try await store.saveHost(PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: key,
            endpoints: ["lan://192.168.1.30:54321"],
            pairedAtUnixSeconds: 3000,
            lastConnectedAtUnixSeconds: 3000
        ))

        #expect(saved.pairedAtUnixSeconds == 1000)
        #expect(saved.groupID == "desk")
        #expect(try await store.loadHosts() == [saved])
        #expect(saved.endpoints == ["lan://192.168.1.30:54321"])
    }
}
