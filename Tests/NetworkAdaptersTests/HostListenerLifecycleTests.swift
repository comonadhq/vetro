import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Testing
@testable import NetworkAdapters

@Suite("HostQuicServer Listener Rebind and Epoch Isolation Suite")
struct HostListenerLifecycleTests {
    @Test("Calling listen with the currently bound port succeeds without Address already in use")
    func listenWithCurrentBoundPortSucceedsWithoutConflict() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            configuration: HostQuicConfiguration(hostName: "Vetro Studio", enableBonjour: true)
        )
        let boundPort = try await server.listen(port: 0)
        let reboundPort = try await server.listen(port: boundPort)
        #expect(reboundPort == boundPort)
        #expect(await server.boundPort == boundPort)

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: boundPort, hostPublicKey: hostKey.publicKey)
        #expect(await server.activePeerPublicKey == clientKey.publicKey)

        await client.close()
        await server.stop()
    }
}
