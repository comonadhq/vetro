import CryptoKit
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Whois Ingress Scoping", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct TailnetIngressScopeTests {
    @Test(
        "OS network rejects Tailscale-range IPs without whois [control:aud10-network-rejects-tailscale-ip]",
        arguments: ["100.64.0.2", "::ffff:100.80.12.10", "fd7a:115c:a1e0::2"]
    )
    func networkListenerRejectsTailscaleRangeIPWithoutCallingEmbeddedWhois(
        rawTailscaleIP: String
    ) async throws {
        let fixture = try await TailnetIngressFixture.start(rawTailscaleIP: rawTailscaleIP)
        do {
            try await assertNetworkRejectsTailscaleIP(on: fixture)
            try await assertRelayAndLANStillSucceed(on: fixture)
            await fixture.tearDown()
        } catch {
            await fixture.tearDown()
            throw error
        }
    }

    @Test("OS network listener rejects Tailscale-range IPs even when embedded Tailnet is stopped")
    func networkListenerRejectsTailscaleRangeIPWhenEmbeddedTailnetIsStopped() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(
                id: String(clientKey.publicKey.hexString.prefix(16)),
                name: "Paired iPhone",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 100
            )
        ])
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            tailnetPeerVerifier: nil,
            remoteAddressExtractor: { _ in "100.64.9.9" }
        )
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(
            throws: NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
        ) {
            _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }
        #expect(await server.activeSessionID == nil)
        await client.close()
        await server.stop()
    }

    @Test("classifyTailnetIngress enforces ingress scoping across full matrix [control:aud10-ingress-classifier-laws]")
    func classifyTailnetIngressCoversFullMatrix() {
        let networkCases: [(String?, TailnetIngressDecision)] = [
            (nil, .localNetwork(normalizedRemoteAddress: nil)),
            ("192.168.1.42", .localNetwork(normalizedRemoteAddress: "192.168.1.42")),
            ("100.63.255.255", .localNetwork(normalizedRemoteAddress: "100.63.255.255")),
            ("100.128.0.0", .localNetwork(normalizedRemoteAddress: "100.128.0.0")),
            ("fd7a:115c:a1e1::1", .localNetwork(normalizedRemoteAddress: "fd7a:115c:a1e1::1")),
            ("100.64.0.0", .rejectTailnetPeer(reason: networkRejectionReason)),
            ("100.127.255.255", .rejectTailnetPeer(reason: networkRejectionReason)),
            (" [::ffff:100.80.12.10%en0] ", .rejectTailnetPeer(reason: networkRejectionReason)),
            ("FD7A:115C:A1E0::2%utun3", .rejectTailnetPeer(reason: networkRejectionReason))
        ]
        for (address, expected) in networkCases {
            let input = TailnetIngressInput(ingress: .network, remoteAddress: address)
            #expect(classifyTailnetIngress(input) == expected)
            #expect(classifyTailnetIngress(input) == classifyTailnetIngress(input))
        }

        let relayCases: [(String?, TailnetIngressDecision)] = [
            (nil, .rejectTailnetPeer(reason: relayRejectionReason)),
            ("192.168.1.42", .rejectTailnetPeer(reason: relayRejectionReason)),
            ("100.63.255.255", .rejectTailnetPeer(reason: relayRejectionReason)),
            ("100.128.0.0", .rejectTailnetPeer(reason: relayRejectionReason)),
            ("fd7a:115c:a1e1::1", .rejectTailnetPeer(reason: relayRejectionReason)),
            ("100.64.0.0", .verifyEmbeddedTailnetPeer(normalizedIP: "100.64.0.0")),
            ("100.127.255.255", .verifyEmbeddedTailnetPeer(normalizedIP: "100.127.255.255")),
            (" [::ffff:100.80.12.10%en0] ", .verifyEmbeddedTailnetPeer(normalizedIP: "100.80.12.10")),
            ("FD7A:115C:A1E0::2%utun3", .verifyEmbeddedTailnetPeer(normalizedIP: "fd7a:115c:a1e0::2"))
        ]
        for (address, expected) in relayCases {
            let input = TailnetIngressInput(ingress: .tailnetRelay, remoteAddress: address)
            #expect(classifyTailnetIngress(input) == expected)
            #expect(classifyTailnetIngress(input) == classifyTailnetIngress(input))
        }
    }
}

private let networkRejectionReason = "Tailscale-range peer must connect through the embedded Tailnet relay"
private let relayRejectionReason = "the relay flow has no tailnet peer"

private func assertNetworkRejectsTailscaleIP(on fixture: TailnetIngressFixture) async throws {
    let deniedError = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
    let reconnectClient = ClientQuicTransport(clientStaticKey: fixture.pairedClientKey)
    await #expect(throws: deniedError) {
        _ = try await reconnectClient.connect(
            host: "127.0.0.1",
            port: fixture.lanPort,
            hostPublicKey: fixture.hostKey.publicKey
        )
    }
    await reconnectClient.close()
    #expect(await whoisCalls(in: fixture.driver.calls).isEmpty)
    #expect(try await fixture.peerStore.loadPeers().first?.tailnetNodeID == nil)
    #expect(await fixture.arbiter.activeSessionID == nil)

    let ticket = await fixture.arbiter.beginPairing(mode: .qrCode)
    let pairingClient = ClientQuicTransport()
    await #expect(throws: deniedError) {
        _ = try await pairingClient.pair(
            host: "127.0.0.1",
            port: fixture.lanPort,
            hostPublicKey: fixture.hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            clientName: "CGNAT Colliding Client"
        )
    }
    await pairingClient.close()
    #expect(await whoisCalls(in: fixture.driver.calls).isEmpty)
    #expect(try await fixture.peerStore.loadPeers().count == 1)
}

private func assertRelayAndLANStillSucceed(on fixture: TailnetIngressFixture) async throws {
    let deniedError = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
    let relayClient = ClientQuicTransport(clientStaticKey: fixture.pairedClientKey)
    do {
        _ = try await relayClient.connect(
            host: "127.0.0.1",
            port: fixture.relayPort,
            hostPublicKey: fixture.hostKey.publicKey
        )
        let activeSession = try #require(await fixture.arbiter.activeSessionID)
        #expect(await fixture.arbiter.activeTransportKind == .tailscaleDirect)
        #expect(await whoisCalls(in: fixture.driver.calls) == [fixture.normalizedIP])
        #expect(try await fixture.peerStore.loadPeers().first?.tailnetNodeID?.rawValue == "EMBEDDEDNODE99")

        let collidingLANClient = ClientQuicTransport(clientStaticKey: fixture.pairedClientKey)
        await #expect(throws: deniedError) {
            _ = try await collidingLANClient.connect(
                host: "127.0.0.1",
                port: fixture.lanPort,
                hostPublicKey: fixture.hostKey.publicKey
            )
        }
        await collidingLANClient.close()
        #expect(await fixture.arbiter.activeSessionID == activeSession)
        #expect(await whoisCalls(in: fixture.driver.calls) == [fixture.normalizedIP])
        await relayClient.close()
    } catch {
        await relayClient.close()
        throw error
    }

    let whoisBeforeLAN = await whoisCalls(in: fixture.driver.calls).count
    fixture.setLANRemote("192.168.1.42")
    let lanClient = ClientQuicTransport(clientStaticKey: fixture.pairedClientKey)
    do {
        _ = try await lanClient.connect(
            host: "127.0.0.1",
            port: fixture.lanPort,
            hostPublicKey: fixture.hostKey.publicKey
        )
        #expect(await fixture.arbiter.activeTransportKind == .localNetwork)
        #expect(await whoisCalls(in: fixture.driver.calls).count == whoisBeforeLAN)
        await lanClient.close()
    } catch {
        await lanClient.close()
        throw error
    }
}

private struct TailnetIngressFixture: Sendable {
    let normalizedIP: String
    let hostKey: NoisePrivateKey
    let pairedClientKey: NoisePrivateKey
    let peerStore: InMemoryPeerStore
    let driver: FakeTailnetNodeDriver
    let arbiter: HostSessionArbiter
    let tailnet: HostTailnet
    let relayServer: HostQuicServer
    let lanServer: HostQuicServer
    let relayPort: UInt16
    let lanPort: UInt16
    let setLANRemote: @Sendable (String) -> Void

    static func start(rawTailscaleIP: String) async throws -> TailnetIngressFixture {
        let normalizedIP = TailscaleAddressClassifier.normalizeIPAddress(rawTailscaleIP)
        let hostKey = NoisePrivateKey()
        let pairedClientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(
                id: String(pairedClientKey.publicKey.hexString.prefix(16)),
                name: "Paired iPhone",
                publicKey: pairedClientKey.publicKey,
                pairedAtUnixSeconds: 100
            )
        ])
        let driver = try FakeTailnetNodeDriver(
            status: makeScopeTestRunningStatus(),
            relaySources: everyLoopbackPort(from: normalizedIP)
        )
        await driver.scriptWhois(
            TailscalePeerIdentity(nodeID: "EMBEDDEDNODE99", loginName: "owner@example.com", isOnline: true),
            for: normalizedIP
        )
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore)
        let tailnet = HostTailnet(
            driver: driver,
            configuration: makeScopeTestNodeConfiguration(),
            polling: TailnetStatusPolling(interval: .milliseconds(10), maxBackoff: .milliseconds(80))
        )
        let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
        let simulatedLANRemote = Mutex<String>(rawTailscaleIP)
        let lanServer = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(hostName: "Studio Mac"),
            remoteAddressExtractor: { _ in simulatedLANRemote.withLock { $0 } }
        )
        do {
            let relayPort = try await relayServer.listen()
            try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
            let lanPort = try await lanServer.listen(port: 0)
            return TailnetIngressFixture(
                normalizedIP: normalizedIP,
                hostKey: hostKey,
                pairedClientKey: pairedClientKey,
                peerStore: peerStore,
                driver: driver,
                arbiter: arbiter,
                tailnet: tailnet,
                relayServer: relayServer,
                lanServer: lanServer,
                relayPort: relayPort,
                lanPort: lanPort,
                setLANRemote: { address in simulatedLANRemote.withLock { $0 = address } }
            )
        } catch {
            await lanServer.stop()
            await tailnet.stopServing()
            await relayServer.stop()
            await arbiter.stopAll()
            throw error
        }
    }

    func tearDown() async {
        await lanServer.stop()
        await tailnet.stopServing()
        await relayServer.stop()
        await arbiter.stopAll()
    }
}

private func makeScopeTestNodeConfiguration() -> TailnetNodeConfiguration {
    TailnetNodeConfiguration(
        nodeName: .vetroNode(deviceName: "Studio Mac"),
        stateDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
        stateKey: SymmetricKey(size: .bits256)
    )
}

private func makeScopeTestRunningStatus() throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "HOSTNODE1"),
            nodeName: .vetroNode(deviceName: "Studio Mac"),
            account: TailnetAccount(
                loginName: "owner@example.com",
                tailnetName: "example.com",
                magicDNSSuffix: "tail1a2b.ts.net"
            ),
            addresses: ["100.64.0.1"],
            keyExpiry: nil
        ),
        homeRelayRegion: "lhr",
        peers: []
    )
}

private func whoisCalls(in calls: [FakeTailnetNodeDriver.Call]) -> [String] {
    calls.compactMap { call in
        guard case let .whois(address) = call else {
            return nil
        }
        return address
    }
}
