import CryptoNoise
import Foundation
@_spi(Testing) import TailnetLive
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Live tailnet Host rename", .serialized, .timeLimit(.minutes(3)))
struct LiveTailnetRenameTests {
    private static let maxReconnects = 10

    /// The long form pairs over the node and polls as the app does. WireGuard then
    /// needs 5 seconds before it greets the restarted Host again.
    private let isLongForm = FullRun.isOn

    @Test("After a pair, a Host rename and a restart, the Client reaches the same stable node ID with 0 new Pairings")
    func renamedHostKeepsItsNodeIDAndPairings() async throws {
        try await withTailnetPair { pair in
            let renamed = try TailnetNodeName(validating: "studio-vetro")
            let hostID = pair.hostSelf.stableNodeID
            let hostKey = NoisePrivateKey()
            let clientKey = NoisePrivateKey()
            let saved = PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            let peerStore = InMemoryPeerStore(initialPeers: isLongForm ? [] : [saved])
            let arbiter = HostSessionArbiter(
                hostStaticKey: hostKey,
                peerStore: peerStore,
                tailscalePeerPolicy: .allowedLogins(["user-2@\(TestControl.tailnetName)"])
            )
            let tailnet = HostTailnet(
                driver: pair.host,
                configuration: pair.hostConfiguration,
                polling: isLongForm
                    ? .standard
                    : TailnetStatusPolling(interval: .milliseconds(50), maxBackoff: .seconds(1)),
                renewStateKey: freshStateKey
            )
            let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
            var failure: (any Error)?
            do {
                let relayPort = try await relayServer.listen()
                try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
                if isLongForm {
                    try await pairClient(clientKey, with: arbiter, hostKey: hostKey, pair: pair)
                }

                try await tailnet.rename(to: renamed)
                let afterRename = try await awaitStatus(of: pair.host) { $0.selfNode?.nodeName == renamed }
                await tailnet.stopServing()
                try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
                let afterRestart = try await awaitRunning(pair.host)
                let hostPeer = try await awaitStatus(of: pair.client) { status in
                    status.peers.contains { $0.stableNodeID == hostID && $0.dnsName.hasPrefix("\(renamed.rawValue).") }
                }
                let reconnected = try await reconnect(clientKey, to: hostID, hostKey: hostKey, pair: pair)

                #expect(afterRename.selfNode?.stableNodeID == hostID)
                #expect(afterRestart.nodeName == renamed)
                #expect(afterRestart.stableNodeID == hostID)
                #expect(hostPeer.peers.contains { $0.stableNodeID == hostID })
                #expect(reconnected)
                #expect(try await peerStore.loadPeers().map(\.publicKeyHex) == [clientKey.publicKey.hexString])
            } catch {
                failure = error
            }
            await tailnet.stopServing()
            await relayServer.stop()
            if let failure {
                throw failure
            }
        }
    }

    private func pairClient(
        _ clientKey: NoisePrivateKey,
        with arbiter: HostSessionArbiter,
        hostKey: NoisePrivateKey,
        pair: TailnetPair
    ) async throws {
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let pathPort = try await pair.client.openPacketPath(to: pair.hostSelf.stableNodeID)
        let ticket = await arbiter.beginPairing(mode: .qrCode)
        _ = try await client.pair(
            host: "127.0.0.1",
            port: pathPort,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "iPhone 17 Pro"
        )
        await client.close()
        await pair.client.closePacketPath(port: pathPort)
    }

    private func reconnect(
        _ clientKey: NoisePrivateKey,
        to hostID: TailnetStableNodeID,
        hostKey: NoisePrivateKey,
        pair: TailnetPair
    ) async throws -> Bool {
        for _ in 0 ..< Self.maxReconnects {
            let client = ClientQuicTransport(clientStaticKey: clientKey)
            let pathPort = try await pair.client.openPacketPath(to: hostID)
            let connected: Bool
            do {
                _ = try await client.connect(host: "127.0.0.1", port: pathPort, hostPublicKey: hostKey.publicKey)
                connected = await client.isConnected
            } catch {
                connected = false
            }
            await client.close()
            await pair.client.closePacketPath(port: pathPort)
            if connected {
                return true
            }
        }
        return false
    }
}
