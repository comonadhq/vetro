import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@Suite("Client Tailnet Pairing Record Persistence")
struct ClientTailnetRecordTests {
    @Test("A QR-paired Host keeps its tailnet route, stable node ID and signer account after a Client restart")
    func tailnetRecordSurvivesClientRestart() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostKey = NoisePrivateKey().publicKey
        let payload = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.20:54321", studioTailnetEndpoint],
            hostName: "Studio Mac",
            stableNodeID: "nStudio1CNTRL",
            signerLoginName: "alex@example.com"
        )
        let context = PairingExecutionContext(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            clientName: "Alex iPhone",
            nowUnixSeconds: 1500,
            hostAllowance: { _ in .free(.extra) },
            transportFactory: { _ in RecordingRouteTransport() }
        )
        _ = try await QRScannerAdapter().pairHost(request: .qr(payload), context: context)

        let restartedStore = PairedHostStore(backend: keychain)
        let hosts = try await restartedStore.loadHosts()
        #expect(hosts.count == 1)
        let loaded = try #require(hosts.first)
        #expect(loaded.stableNodeID == "nStudio1CNTRL")
        #expect(loaded.signerLoginName == "alex@example.com")
        #expect(try loaded.tailscaleRoute == studioTailnetRoute())
        #expect(loaded.localNetworkRoute == .localNetwork(host: "192.168.1.20", port: 54321))
    }
}
