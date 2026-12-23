import CryptoKit
import CryptoNoise
import Foundation
import Network
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Host Serving into a Loopback Relay Listener", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct TailnetHostServingTests {
    @Test(
        "A relay flow with no tailnet peer fails before whois and Noise",
        arguments: [nil, TailnetEndpoint(address: "192.168.1.50", port: 41641)]
    )
    func relayFlowWithoutTailnetPeerFailsBeforeNoise(relaySource: TailnetEndpoint?) async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(),
            relaySources: relaySourcesForAnyClientPort(relaySource)
        )
        let host = try await ServedHostTailnet.start(driver: driver)
        let client = ClientQuicTransport(clientStaticKey: host.clientKey)

        await #expect(throws: NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")) {
            try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }
        #expect(await whoisAddresses(in: driver.calls).isEmpty)
        #expect(await host.arbiter.activeSessionID == nil)
        #expect(await host.arbiter.noiseHandshakeAttemptCount == 0)

        await client.close()
        await host.tearDown()
    }

    @Test(
        "Only an IPv4 loopback source can claim the tailnet peer of a relay flow port",
        arguments: [
            ("127.0.0.1", relayFlowPeer),
            ("192.168.1.50", nil),
            ("fd7a:115c:a1e0::2", nil)
        ]
    )
    func onlyLoopbackSourceClaimsRelayFlowPort(sourceHost: String, expectedPeer: TailnetEndpoint?) {
        let relayFlowPort: NWEndpoint.Port = 50123
        let driver = FakeTailnetNodeDriver(relaySources: [relayFlowPort.rawValue: relayFlowPeer])

        let flow = classifyRelayFlow(.hostPort(host: NWEndpoint.Host(sourceHost), port: relayFlowPort), driver: driver)

        #expect(flow?.peer == expectedPeer)
    }

    @Test("A rejected dial closes the relay flow of the tailnet peer that the Host saw at accept")
    func rejectedDialClosesTheRelayFlowOfItsAcceptedPeer() async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(),
            relaySources: relaySourcesForAnyClientPort(relayFlowPeer)
        )
        let host = try await ServedHostTailnet.start(driver: driver)
        let client = ClientQuicTransport(clientStaticKey: host.clientKey)
        await driver.holdNext(.whois)
        let dial = Task {
            try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }
        await driver.untilHeld()
        driver.reassignRelaySources(relaySourcesForAnyClientPort(TailnetEndpoint(address: "100.64.0.3", port: 41641)))
        await driver.releaseHeld()

        await #expect(throws: NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")) {
            try await dial.value
        }
        let dialPort = try #require(driver.classifiedPorts.first)
        #expect(try await waitUntil { await driver.calls.contains { $0.closedFlowPort != nil } })
        let flowCloses = await driver.calls.filter { $0.closedFlowPort != nil }
        #expect(flowCloses.allSatisfy { $0 == .closeFlow(loopbackPort: dialPort, peer: relayFlowPeer) })

        await client.close()
        await host.tearDown()
    }

    @Test("An allowed tailnet peer whose Noise fails gets the rejection and keeps its relay flow open")
    func noiseFailureKeepsTheRelayFlowOfAnAllowedPeer() async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(),
            relaySources: relaySourcesForAnyClientPort(relayFlowPeer)
        )
        await driver.scriptWhois(onlinePeer("owner@example.com"), for: relayFlowPeer.address)
        let host = try await ServedHostTailnet.start(driver: driver)
        let unpaired = ClientQuicTransport(clientStaticKey: NoisePrivateKey())

        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            try await unpaired.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }
        let unpairedPort = try #require(driver.classifiedPorts.first)

        await driver.scriptWhois(onlinePeer("intruder@example.com"), for: relayFlowPeer.address)
        let intruder = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")) {
            try await intruder.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }
        let intruderPort = try #require(driver.classifiedPorts.subtracting([unpairedPort]).first)
        await driver.untilFlowCloses(loopbackPort: intruderPort)
        let closedFlowPorts = await driver.calls.compactMap(\.closedFlowPort)

        #expect(closedFlowPorts == [intruderPort])

        await intruder.close()
        await unpaired.close()
        await host.tearDown()
    }

    @Test(
        "Only a whois or signer policy reject of the peer closes its relay flow [control:relay-denied-flow-closes]",
        arguments: [
            (RelayFlowReject.clientHandshakeTimeout, nil, 0),
            (.whoisTimeout, HandshakeRejectionCode.tailscaleLocalAPIUnavailable, 0),
            (.whoisDenial, .tailscalePeerDenied, 1),
            (.signerPolicyDenial, .tailscalePeerDenied, 1)
        ]
    )
    func onlyAPeerRejectClosesTheRelayFlow(
        reject: RelayFlowReject,
        reply: HandshakeRejectionCode?,
        flowCloses: Int
    ) async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(),
            relaySources: relaySourcesForAnyClientPort(relayFlowPeer)
        )
        var whoisTimeoutSeconds: TimeInterval = 3
        var handshakeTimeoutSeconds: TimeInterval = 5
        switch reject {
        case .clientHandshakeTimeout:
            handshakeTimeoutSeconds = 0.2
        case .whoisTimeout:
            await driver.holdNext(.whois)
            whoisTimeoutSeconds = 0.05
        case .whoisDenial:
            break
        case .signerPolicyDenial:
            await driver.scriptWhois(onlinePeer("intruder@example.com"), for: relayFlowPeer.address)
        }
        let host = try await ServedHostTailnet.start(
            driver: driver,
            whoisTimeoutSeconds: whoisTimeoutSeconds,
            handshakeTimeoutSeconds: handshakeTimeoutSeconds
        )
        let channel = try await openRawQuicChannel(port: host.relayPort)
        let clientHandshake = try reconnectHandshake(from: host.clientKey, to: host.hostKey.publicKey)

        try await channel.sendRaw(reject == .clientHandshakeTimeout ? clientHandshake.prefix(1) : clientHandshake)

        if let reply {
            #expect(try await HandshakeServerResponse.read(from: channel) == .rejected(reply))
        }

        await #expect(throws: NetworkAdapterError.self) {
            try await channel.readExact(count: 1)
        }
        let rejectedPort = try #require(driver.classifiedPorts.first)
        let closedFlowPorts = await driver.calls.compactMap(\.closedFlowPort)
        #expect(closedFlowPorts == Array(repeating: rejectedPort, count: flowCloses))

        await driver.releaseHeld()
        await channel.close()
        await host.tearDown()
    }

    @Test("A node that leaves the running state removes the verifier and ends the tailnet Session")
    func nodeLeavingRunningEndsTheTailnetSession() async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(),
            relaySources: relaySourcesForAnyClientPort(TailnetEndpoint(address: "100.64.0.2", port: 41641))
        )
        await driver.scriptWhois(onlinePeer("owner@example.com"), for: "100.64.0.2")
        let host = try await ServedHostTailnet.start(driver: driver)
        let client = ClientQuicTransport(clientStaticKey: host.clientKey)
        let redial = ClientQuicTransport(clientStaticKey: host.clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        let relayStart = FakeTailnetNodeDriver.Call.startRelay(
            tailnetPort: TailnetRoute.vetroPort,
            loopbackPort: host.relayPort
        )
        #expect(await driver.calls.contains(relayStart))
        #expect(await host.arbiter.activeTransportKind == .tailscaleDirect)

        await driver.scriptStatus(TailnetNodeStatus(
            backendState: .needsLogin,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))

        #expect(try await waitUntil { await host.arbiter.activeSessionID == nil })
        let noVerifier = NetworkAdapterError.tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI is unavailable")
        await #expect(throws: noVerifier) {
            try await redial.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }

        await redial.close()
        await client.close()
        await host.tearDown()
    }
}

private let relayFlowPeer = TailnetEndpoint(address: "100.64.0.2", port: 41641)

enum RelayFlowReject: Sendable {
    case clientHandshakeTimeout
    case whoisTimeout
    case whoisDenial
    case signerPolicyDenial
}

private func onlinePeer(_ loginName: String) -> TailscalePeerIdentity {
    TailscalePeerIdentity(nodeID: "CLIENTNODE2", loginName: loginName, isOnline: true)
}

private func openRawQuicChannel(port: UInt16) async throws -> QuicStreamChannel {
    let queue = DispatchQueue(label: "test.tailnet.relay.raw")
    let nwPort = try #require(NWEndpoint.Port(rawValue: port))
    let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
    let connection = NWConnection(to: endpoint, using: makeClientQuicParameters(to: endpoint, queue: queue))
    try await waitUntilConnectionReady(connection, queue: queue)
    return QuicStreamChannel(connection: connection)
}

private func reconnectHandshake(from clientKey: NoisePrivateKey, to hostKey: NoisePublicKey) throws -> Data {
    var initiator = try HandshakeState(
        pattern: .ik,
        role: .initiator,
        localStatic: clientKey,
        remoteStatic: hostKey,
        prologue: HostQuicConfiguration.protocolPrologue
    )
    return try HandshakeClientMessage.reconnect(noiseMessage1: initiator.writeMessage()).encode()
}

private struct ServedHostTailnet {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let arbiter: HostSessionArbiter
    let tailnet: HostTailnet
    let relayServer: HostQuicServer
    let relayPort: UInt16

    static func start(
        driver: FakeTailnetNodeDriver,
        whoisTimeoutSeconds: TimeInterval = 3,
        handshakeTimeoutSeconds: TimeInterval = 5
    ) async throws -> ServedHostTailnet {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "c1", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            ]),
            whoisTimeoutSeconds: whoisTimeoutSeconds
        )
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "MacBook Pro"),
                stateDirectory: FileManager.default.temporaryDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .milliseconds(10), maxBackoff: .milliseconds(80))
        )
        let relayServer = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(handshakeTimeoutSeconds: handshakeTimeoutSeconds),
            ingress: .tailnetRelay(driver)
        )
        let relayPort = try await relayServer.listen()
        try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
        return ServedHostTailnet(
            hostKey: hostKey,
            clientKey: clientKey,
            arbiter: arbiter,
            tailnet: tailnet,
            relayServer: relayServer,
            relayPort: relayPort
        )
    }

    func tearDown() async {
        await tailnet.stopServing()
        await relayServer.stop()
    }
}

private func runningStatus() throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "HOSTNODE1"),
            nodeName: .vetroNode(deviceName: "MacBook Pro"),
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

private func relaySourcesForAnyClientPort(_ source: TailnetEndpoint?) -> [UInt16: TailnetEndpoint] {
    guard let source else {
        return [:]
    }
    return Dictionary(uniqueKeysWithValues: (1 ... UInt16.max).map { ($0, source) })
}

private func whoisAddresses(in calls: [FakeTailnetNodeDriver.Call]) -> [String] {
    calls.compactMap { call in
        guard case let .whois(remoteAddress) = call else {
            return nil
        }
        return remoteAddress
    }
}

private func waitUntil(_ condition: () async -> Bool) async throws -> Bool {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if await condition() {
            return true
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}
