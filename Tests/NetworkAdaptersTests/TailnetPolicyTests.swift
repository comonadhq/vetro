import CryptoKit
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Policy of the Host Node Signer", .serialized, .timeLimit(.minutes(1)))
struct TailnetPolicyTests {
    struct SignerRow: Sendable {
        let peer: TailscalePeerIdentity
        let otherPeersOptIn: TailscalePeerPolicy?
        let expected: AccessPolicyError?
    }

    enum TailnetJoin: Sendable {
        case reconnectAfterLANPairing
        case pairingOverTailnet
    }

    static let signerRows = [
        SignerRow(peer: onlinePeer("owner@example.com"), otherPeersOptIn: nil, expected: nil),
        SignerRow(
            peer: TailscalePeerIdentity(nodeID: clientNodeID, loginName: "owner@example.com", isOnline: false),
            otherPeersOptIn: nil,
            expected: .tailscalePeerOffline
        ),
        SignerRow(peer: onlinePeer("friend@example.com"), otherPeersOptIn: nil, expected: .tailscalePeerDenied),
        SignerRow(peer: onlinePeer("friend@example.com"), otherPeersOptIn: friendOptIn, expected: nil),
        SignerRow(peer: onlinePeer("guest@example.com"), otherPeersOptIn: friendOptIn, expected: .tailscalePeerDenied),
        SignerRow(peer: taggedPeer("owner@example.com"), otherPeersOptIn: nil, expected: .tailscalePeerDenied),
        SignerRow(peer: taggedPeer("owner@example.com"), otherPeersOptIn: serverTagOptIn, expected: nil),
        SignerRow(peer: onlinePeer(""), otherPeersOptIn: nil, expected: .tailscalePeerDenied)
    ]

    @Test(
        "The signer policy admits the untagged signer and opted-in peers, and denies each other peer",
        arguments: signerRows
    )
    func signerPolicyDecision(row: SignerRow) {
        let policy = TailnetSignerPolicy(signerLoginName: "Owner@Example.com", otherPeersOptIn: row.otherPeersOptIn)
        let denial: AccessPolicyError?
        do {
            try policy.authorize(row.peer)
            denial = nil
        } catch {
            denial = error
        }
        #expect(denial == row.expected)
    }

    @Test("A blank signer is no signer and denies an untagged peer with the same blank login", arguments: ["", "  "])
    func blankSignerDeniesABlankLoginPeer(blankLogin: String) {
        let policy = TailnetSignerPolicy(signerLoginName: blankLogin)

        #expect(throws: AccessPolicyError.tailscalePeerDenied) {
            try policy.authorize(onlinePeer(blankLogin))
        }
    }

    @Test("A Host that starts from its stored sign-in denies another tailnet user before Noise and admits its signer")
    func startedHostAdmitsOnlyItsSigner() async throws {
        let ownerKey = NoisePrivateKey()
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: clientAddress)
        )
        await driver.scriptWhois(onlinePeer("intruder@example.com"), for: clientAddress)
        let host = try await PolicyHost.serve(driver: driver, pairedKeys: [ownerKey])
        let ticket = await host.arbiter.beginPairing(mode: .qrCode)
        let noise = NoiseObserver()
        let intruder = ClientQuicTransport()

        await #expect(throws: deniedBeforeNoise) {
            try await intruder.pair(
                host: "127.0.0.1",
                port: host.relayPort,
                hostPublicKey: host.hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                onProvisionalSAS: { _ in await noise.markReached() }
            )
        }
        #expect(await noise.wasReached == false)
        #expect(await host.arbiter.activeSessionID == nil)

        await driver.scriptWhois(onlinePeer("owner@example.com"), for: clientAddress)
        let owner = ClientQuicTransport(clientStaticKey: ownerKey)
        _ = try await owner.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        #expect(await host.arbiter.activePeerPublicKey == ownerKey.publicKey)

        await owner.close()
        await intruder.close()
        await host.tearDown()
    }

    @Test(
        "A dial that whois or the signer policy denies gets the denial before Noise, and then its relay flow closes",
        arguments: [nil, onlinePeer("intruder@example.com")]
    )
    func deniedDialClosesTheRelayFlowOfItsPeer(whoisAnswer: TailscalePeerIdentity?) async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: clientAddress)
        )
        if let whoisAnswer {
            await driver.scriptWhois(whoisAnswer, for: clientAddress)
        }
        let host = try await PolicyHost.serve(driver: driver, pairedKeys: [])
        let ticket = await host.arbiter.beginPairing(mode: .qrCode)
        let intruder = ClientQuicTransport()

        await #expect(throws: deniedBeforeNoise) {
            try await intruder.pair(
                host: "127.0.0.1",
                port: host.relayPort,
                hostPublicKey: host.hostKey.publicKey,
                preSharedKey: ticket.preSharedKey
            )
        }
        #expect(try await waitUntil { await driver.calls.contains(.closeFlow(remoteAddress: clientAddress)) })

        await intruder.close()
        await host.tearDown()
    }

    @Test("A re-auth as another user ends the old user Session, denies its new dial and admits the new user")
    func reauthAsAnotherUserEvictsTheOldUser() async throws {
        let aliceKey = NoisePrivateKey()
        let bobKey = NoisePrivateKey()
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "alice@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: clientAddress)
        )
        await driver.scriptWhois(onlinePeer("alice@example.com"), for: clientAddress)
        let host = try await PolicyHost.serve(driver: driver, pairedKeys: [aliceKey, bobKey])
        let alice = ClientQuicTransport(clientStaticKey: aliceKey)
        _ = try await alice.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        #expect(await host.arbiter.activePeerPublicKey == aliceKey.publicKey)

        try await driver.scriptStatus(runningStatus(signer: "bob@example.com", hostNode: "HOSTNODE2"))

        #expect(try await waitUntil { await host.arbiter.activeSessionID == nil })
        let aliceRedial = ClientQuicTransport(clientStaticKey: aliceKey)
        await #expect(throws: deniedBeforeNoise) {
            try await aliceRedial.connect(
                host: "127.0.0.1",
                port: host.relayPort,
                hostPublicKey: host.hostKey.publicKey
            )
        }
        await driver.scriptWhois(onlinePeer("bob@example.com"), for: clientAddress)
        let bob = ClientQuicTransport(clientStaticKey: bobKey)
        _ = try await bob.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        #expect(await host.arbiter.activePeerPublicKey == bobKey.publicKey)

        await bob.close()
        await aliceRedial.close()
        await alice.close()
        await host.tearDown()
    }

    @Test("A pairing flow on a relay port with no relay flow fails before whois and Noise")
    func unknownRelayPortFailsBeforeNoise() async throws {
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: [1: TailnetEndpoint(address: clientAddress, port: 41641)]
        )
        await driver.scriptWhois(onlinePeer("owner@example.com"), for: clientAddress)
        let host = try await PolicyHost.serve(driver: driver, pairedKeys: [])
        let ticket = await host.arbiter.beginPairing(mode: .qrCode)
        let noise = NoiseObserver()
        let client = ClientQuicTransport()

        await #expect(throws: deniedBeforeNoise) {
            try await client.pair(
                host: "127.0.0.1",
                port: host.relayPort,
                hostPublicKey: host.hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                onProvisionalSAS: { _ in await noise.markReached() }
            )
        }
        #expect(await noise.wasReached == false)
        #expect(await driver.calls.contains(.whois(remoteAddress: clientAddress)) == false)
        #expect(await host.arbiter.activeSessionID == nil)

        await client.close()
        await host.tearDown()
    }

    @Test(
        "A Client that joins over the tailnet gets its node ID saved in its Pairing",
        arguments: [TailnetJoin.reconnectAfterLANPairing, .pairingOverTailnet]
    )
    func tailnetJoinSavesTheClientNodeID(join: TailnetJoin) async throws {
        let clientKey = NoisePrivateKey()
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: clientAddress)
        )
        await driver.scriptWhois(onlinePeer("owner@example.com"), for: clientAddress)
        let host = try await PolicyHost.serve(
            driver: driver,
            pairedKeys: join == .reconnectAfterLANPairing ? [clientKey] : []
        )
        let client = ClientQuicTransport(clientStaticKey: clientKey)

        switch join {
        case .reconnectAfterLANPairing:
            _ = try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        case .pairingOverTailnet:
            let ticket = await host.arbiter.beginPairing(mode: .qrCode)
            _ = try await client.pair(
                host: "127.0.0.1",
                port: host.relayPort,
                hostPublicKey: host.hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "Alex iPhone"
            )
        }

        let expected = try PairedPeer(
            id: String(clientKey.publicKey.hexString.prefix(16)),
            name: "Alex iPhone",
            publicKey: clientKey.publicKey,
            pairedAtUnixSeconds: pairedAtUnixSeconds,
            tailnetNodeID: TailnetStableNodeID(validating: clientNodeID)
        )
        #expect(try await host.peerStore.loadPeers() == [expected])

        await client.close()
        await host.tearDown()
    }

    @Test(
        "A Client revoked while its node ID save waits stays revoked and cannot dial, even if a later revoke fails"
    )
    func revokeDuringNodeIDSaveKeepsTheClientRevoked() async throws {
        let clientKey = NoisePrivateKey()
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: clientAddress)
        )
        await driver.scriptWhois(onlinePeer("owner@example.com"), for: clientAddress)
        let records = InMemoryPeerStore(initialPeers: [pairedPeer(clientKey)])
        let store = NodeIDWriteGatedStore(records: records)
        let host = try await PolicyHost.serve(driver: driver, records: records, arbiterStore: store)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let reconnect = Task {
            try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }

        await store.waitUntilNodeIDWriteHeld()
        try await host.arbiter.revokePeer(publicKey: clientKey.publicKey)
        await store.failNextRevoke()
        await store.releaseNodeIDWriteAndWaitUntilFinished()

        #expect(try await records.loadPeers().isEmpty)
        let redial = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            try await redial.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }

        _ = await reconnect.result
        await redial.close()
        await client.close()
        await host.tearDown()
    }

    @Test("A paired list saved before node IDs loads each Pairing, and a saved node ID loads again")
    func pairedListLoadsAcrossTheNodeIDField() throws {
        let firstKey = NoisePrivateKey().publicKey
        let secondKey = NoisePrivateKey().publicKey
        let savedBeforeNodeIDs = Data("""
        [
          {"id":"c1","name":"Alex iPhone","publicKeyHex":"\(firstKey.hexString)","pairedAtUnixSeconds":100},
          {"id":"c2","name":"Alex iPad","publicKeyHex":"\(secondKey.hexString)","pairedAtUnixSeconds":101}
        ]
        """.utf8)
        let withNodeID = try PairedPeer(
            id: "c3",
            name: "Alex Phone",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 102,
            tailnetNodeID: TailnetStableNodeID(validating: clientNodeID)
        )

        let loaded = try JSONDecoder().decode([PairedPeer].self, from: savedBeforeNodeIDs)
        let reloaded = try JSONDecoder().decode([PairedPeer].self, from: JSONEncoder().encode([withNodeID]))

        #expect(loaded == [
            PairedPeer(id: "c1", name: "Alex iPhone", publicKey: firstKey, pairedAtUnixSeconds: 100),
            PairedPeer(id: "c2", name: "Alex iPad", publicKey: secondKey, pairedAtUnixSeconds: 101)
        ])
        #expect(reloaded == [withNodeID])
    }
}

private let friendOptIn = TailscalePeerPolicy.allowedLogins(["friend@example.com"])
private let serverTag = "tag:server"
private let serverTagOptIn = TailscalePeerPolicy.allowedTags([serverTag])
private let clientAddress = "100.64.0.2"
private let clientNodeID = "CLIENTNODE2"
private let pairedAtUnixSeconds: Int64 = 100
private let deniedBeforeNoise = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")

private struct PolicyHost {
    let hostKey: NoisePrivateKey
    let peerStore: InMemoryPeerStore
    let arbiter: HostSessionArbiter
    let tailnet: HostTailnet
    let relayServer: HostQuicServer
    let relayPort: UInt16

    static func serve(driver: FakeTailnetNodeDriver, pairedKeys: [NoisePrivateKey]) async throws -> PolicyHost {
        let records = InMemoryPeerStore(initialPeers: pairedKeys.map(pairedPeer))
        return try await serve(driver: driver, records: records, arbiterStore: records)
    }

    static func serve(
        driver: FakeTailnetNodeDriver,
        records peerStore: InMemoryPeerStore,
        arbiterStore: any PeerStore
    ) async throws -> PolicyHost {
        let hostKey = NoisePrivateKey()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: arbiterStore,
            clock: { pairedAtUnixSeconds }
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
        let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
        let relayPort = try await relayServer.listen()
        try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
        return PolicyHost(
            hostKey: hostKey,
            peerStore: peerStore,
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

private actor NoiseObserver {
    private(set) var wasReached = false

    func markReached() {
        wasReached = true
    }
}

private actor NodeIDWriteGatedStore: PeerStore {
    private let records: InMemoryPeerStore
    private var isHoldArmed = true
    private var holdEntryWaiter: CheckedContinuation<Void, Never>?
    private var heldWrite: CheckedContinuation<Void, Never>?
    private var writeFinishWaiter: CheckedContinuation<Void, Never>?
    private var failsNextRevoke = false

    init(records: InMemoryPeerStore) {
        self.records = records
    }

    func waitUntilNodeIDWriteHeld() async {
        guard heldWrite == nil else {
            return
        }
        await withCheckedContinuation { holdEntryWaiter = $0 }
    }

    func releaseNodeIDWriteAndWaitUntilFinished() async {
        await withCheckedContinuation { continuation in
            writeFinishWaiter = continuation
            heldWrite?.resume()
            heldWrite = nil
        }
    }

    func failNextRevoke() {
        failsNextRevoke = true
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        try await records.loadPeers()
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        if peer.tailnetNodeID != nil {
            await holdNodeIDWrite()
        }
        defer { finishNodeIDWrite() }
        try await records.savePeer(peer)
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        await holdNodeIDWrite()
        defer { finishNodeIDWrite() }
        try await records.updateTailnetNodeID(nodeID, ofPeerWith: publicKey)
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        guard !failsNextRevoke else {
            failsNextRevoke = false
            throw .peerPersistenceFailed("revoke failed")
        }
        try await records.revokePeer(publicKey: publicKey)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        try await records.containsPeer(publicKey: publicKey)
    }

    private func holdNodeIDWrite() async {
        guard isHoldArmed else {
            return
        }
        isHoldArmed = false
        await withCheckedContinuation { continuation in
            heldWrite = continuation
            holdEntryWaiter?.resume()
            holdEntryWaiter = nil
        }
    }

    private func finishNodeIDWrite() {
        writeFinishWaiter?.resume()
        writeFinishWaiter = nil
    }
}

private func pairedPeer(_ key: NoisePrivateKey) -> PairedPeer {
    PairedPeer(
        id: String(key.publicKey.hexString.prefix(16)),
        name: "Alex iPhone",
        publicKey: key.publicKey,
        pairedAtUnixSeconds: pairedAtUnixSeconds
    )
}

private func onlinePeer(_ loginName: String) -> TailscalePeerIdentity {
    TailscalePeerIdentity(nodeID: clientNodeID, loginName: loginName, isOnline: true)
}

private func taggedPeer(_ loginName: String) -> TailscalePeerIdentity {
    TailscalePeerIdentity(nodeID: clientNodeID, loginName: loginName, tags: [serverTag], isOnline: true)
}

private func runningStatus(signer: String, hostNode: String) throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .running,
        signInURL: nil,
        selfNode: TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: hostNode),
            nodeName: .vetroNode(deviceName: "MacBook Pro"),
            account: TailnetAccount(loginName: signer, tailnetName: "example.com", magicDNSSuffix: "tail1a2b.ts.net"),
            addresses: ["100.64.0.1"],
            keyExpiry: nil
        ),
        homeRelayRegion: "lhr",
        peers: []
    )
}

private func everyLoopbackPort(from address: String) -> [UInt16: TailnetEndpoint] {
    let source = TailnetEndpoint(address: address, port: 41641)
    return Dictionary(uniqueKeysWithValues: (1 ... UInt16.max).map { ($0, source) })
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
