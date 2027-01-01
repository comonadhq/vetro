import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Peer Check at Each Status Read", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct TailnetPeerRecheckTests {
    enum PeerChange: Sendable, CaseIterable {
        case newTag
        case newTagWhileOffline
        case otherUser
        case removedFromTheTailnet
    }

    enum UnprovenPeer: Sendable, CaseIterable {
        case offline
        case failedLookup
    }

    @Test(
        "A peer that the policy denies loses its Session at the next status read [control:recheck-denied-peer-ends]",
        arguments: PeerChange.allCases
    )
    func deniedPeerLosesItsSession(change: PeerChange) async throws {
        let host = try await ConnectedHost.start()
        switch change {
        case .newTag:
            await host.driver.scriptWhois(peer(tags: ["tag:guest"]), for: peerAddress)
        case .newTagWhileOffline:
            await host.driver.scriptWhois(peer(tags: ["tag:guest"], isOnline: false), for: peerAddress)
        case .otherUser:
            await host.driver.scriptWhois(peer(loginName: "friend@example.com"), for: peerAddress)
        case .removedFromTheTailnet:
            await host.driver.scriptWhoisFailure(.tailscalePeerDenied("no such peer"), for: peerAddress)
        }

        try await host.readStatusAndCheckPeers()

        #expect(await host.hasEndedSession())
        #expect(await host.arbiter.activeSessionID == nil)
        await host.tearDown()
    }

    @Test(
        "An unproven peer loses its Session after 15 checks in a row, not before [control:recheck-unproven-peer-ends]",
        arguments: UnprovenPeer.allCases
    )
    func unprovenPeerLosesItsSessionLater(unproven: UnprovenPeer) async throws {
        let host = try await ConnectedHost.start()
        let session = try #require(await host.arbiter.activeSessionID)

        await host.makePeer(unproven)
        for _ in 1 ... 14 {
            try await host.readStatusAndCheckPeers()
        }
        await host.driver.scriptWhois(peer(), for: peerAddress)
        try await host.readStatusAndCheckPeers()
        await host.makePeer(unproven)
        for _ in 1 ... 14 {
            try await host.readStatusAndCheckPeers()
        }
        let afterFourteenChecksInARow = await host.arbiter.activeSessionID
        try await host.readStatusAndCheckPeers()

        #expect(afterFourteenChecksInARow == session)
        #expect(await host.hasEndedSession())
        await host.tearDown()
    }

    @Test("A node loss ends the Session also while a peer check hangs [control:recheck-never-blocks-node-loss]")
    func nodeLossDoesNotWaitForAPeerCheck() async throws {
        let host = try await ConnectedHost.start(whoisTimeoutSeconds: 600)
        await host.driver.holdNext(.whois)
        await host.driver.answerStatusRead(.success(host.status))
        await host.driver.untilHeld(.whois)

        await host.driver.answerStatusRead(.success(TailnetNodeStatus(
            backendState: .needsMachineAuth,
            signInURL: nil,
            selfNode: host.status.selfNode,
            homeRelayRegion: nil,
            peers: []
        )))
        let endedDuringTheCheck = await host.hasEndedSession()
        await host.driver.releaseHeld(.whois)

        #expect(endedDuringTheCheck)
        await host.tearDown()
    }

    @Test("A Sign Out does not wait for a peer check that hangs [control:recheck-never-blocks-sign-out]")
    func signOutDoesNotWaitForAPeerCheck() async throws {
        let host = try await ConnectedHost.start(whoisTimeoutSeconds: 600)
        await host.driver.holdNext(.whois)
        await host.driver.answerStatusRead(.success(host.status))
        await host.driver.untilHeld(.whois)

        let signOutEnd = Task {
            try? await host.tailnet.signOut(pairings: InMemoryPeerStore())
        }
        let endedDuringTheCheck = await host.hasEndedSession()
        await host.driver.releaseHeld(.whois)
        await signOutEnd.value

        #expect(endedDuringTheCheck)
        await host.tearDown()
    }

    enum LineCloser: Sendable, CaseIterable {
        case deniedPeer, unprovenPeer, newRule, newSigner
    }

    @Test(
        "A Tailscale change ends the line of a lent phone too [control:word-tailscale]",
        arguments: LineCloser.allCases
    )
    func tailscaleChangeEndsTheLine(closer: LineCloser) async throws {
        let host = try await ConnectedHost.start()
        await host.arbiter.setWordLineHandler { open in
            while await open.line.next() != nil {}
        }
        let phone = await ClientQuicTransport(clientStaticKey: host.client.clientStaticKey)
        let line = try await phone.openWordLine(
            endpoint: phone.quicEndpoint(host: "127.0.0.1", port: host.policyHost.relayPort),
            hostPublicKey: host.policyHost.hostKey.publicKey,
            timeoutSeconds: 5
        )
        try await host.readStatusAndCheckPeers()
        #expect(await host.arbiter.wordLines.open != nil)
        switch closer {
        case .deniedPeer:
            await host.driver.scriptWhois(peer(tags: ["tag:guest"]), for: peerAddress)
            try await host.readStatusAndCheckPeers()
        case .unprovenPeer:
            await host.makePeer(.failedLookup)
            for _ in 1 ... 15 {
                #expect(await host.arbiter.wordLines.open != nil)
                try await host.readStatusAndCheckPeers()
            }
        case .newRule:
            await host.arbiter.setTailscalePeerPolicy(nil)
        case .newSigner:
            await host.arbiter.setTailnetPeerVerifier(nil)
        }
        #expect(await line.next() == nil)
        #expect(await host.arbiter.wordLines.open == nil)
        await host.tearDown()
    }
}

private struct ConnectedHost {
    let driver: FakeTailnetNodeDriver
    let status: TailnetNodeStatus
    let policyHost: PolicyHost
    let client: ClientQuicTransport

    var arbiter: HostSessionArbiter {
        policyHost.arbiter
    }

    var tailnet: HostTailnet {
        policyHost.tailnet
    }

    static func start(whoisTimeoutSeconds: TimeInterval = 3) async throws -> ConnectedHost {
        let status = try runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1")
        let driver = FakeTailnetNodeDriver(status: status, relaySources: everyLoopbackPort(from: peerAddress))
        await driver.scriptWhois(peer(), for: peerAddress)
        let clientKey = NoisePrivateKey()
        let host = try await PolicyHost.serve(
            driver: driver,
            pairedKeys: [clientKey],
            whoisTimeoutSeconds: whoisTimeoutSeconds
        )
        await driver.gateStatusReads()
        await driver.untilStatusReadWaits()
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        return ConnectedHost(driver: driver, status: status, policyHost: host, client: client)
    }

    func makePeer(_ unproven: TailnetPeerRecheckTests.UnprovenPeer) async {
        switch unproven {
        case .offline:
            await driver.scriptWhois(peer(isOnline: false), for: peerAddress)
        case .failedLookup:
            await driver.scriptWhoisFailure(.tailscaleLocalAPIUnavailable("the lookup failed"), for: peerAddress)
        }
    }

    func readStatusAndCheckPeers() async throws {
        let checksBefore = await driver.whoisCount
        await driver.answerStatusRead(.success(status))
        try #require(await reached { await driver.whoisCount == checksBefore + 1 })
        await driver.untilStatusReadWaits()
    }

    func hasEndedSession() async -> Bool {
        await reached { await arbiter.activeSessionID == nil }
    }

    func tearDown() async {
        await client.close()
        await policyHost.tearDown()
    }

    private func reached(_ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return await condition()
    }
}

private let peerAddress = "100.64.0.2"

private func peer(
    loginName: String = "owner@example.com",
    tags: Set<String> = [],
    isOnline: Bool = true
) -> TailscalePeerIdentity {
    TailscalePeerIdentity(nodeID: "CLIENTNODE1", loginName: loginName, tags: tags, isOnline: isOnline)
}
