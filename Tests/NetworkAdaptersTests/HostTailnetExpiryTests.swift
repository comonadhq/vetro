import CryptoKit
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite(
    "Host Tailnet Session on Node Loss and Failed Status Reads",
    .loopbackNetwork,
    .serialized,
    .timeLimit(.minutes(1))
)
struct HostTailnetExpiryTests {
    typealias StatusRead = Result<TailnetNodeStatus, TailnetDriverError>

    struct NodeLossRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let reads: [StatusRead]
        let endsSession: Bool
    }

    @Test(
        "One failed read keeps the state, and a second one in a row reports it [control:nodeloss-one-failed-read]"
    )
    func failedReadsInARow() async throws {
        let node = try hostNode()
        let driver = FakeTailnetNodeDriver(status: runningStatus(node))
        let runtime = TailnetNodeRuntime(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: node.nodeName,
                stateDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .milliseconds(1), maxBackoff: .milliseconds(1))
        )
        try await runtime.start()
        await driver.gateStatusReads()

        await driver.answerStatusRead(.failure(unreachable))
        await driver.untilStatusReadWaits()
        let afterOneFailure = await runtime.state
        await driver.answerStatusRead(.success(runningStatus(node)))
        await driver.answerStatusRead(.failure(unreachable))
        await driver.untilStatusReadWaits()
        let afterAFailureThatFollowsASuccess = await runtime.state
        await driver.answerStatusRead(.failure(unreachable))
        await driver.untilStatusReadWaits()
        let afterTwoFailures = await runtime.state

        #expect(afterOneFailure == .running(node))
        #expect(afterAFailureThatFollowsASuccess == .running(node))
        #expect(afterTwoFailures == .failed(.library(code: 7)))
        await runtime.stop()
    }

    @Test(
        "Node loss ends the Host tailnet Session and keeps each Pairing [control:nodeloss-host-session-ends]",
        arguments: try [
            NodeLossRow(
                testDescription: "signed out with an expired key",
                reads: [.success(keyExpiredStatus())],
                endsSession: true
            ),
            NodeLossRow(
                testDescription: "awaiting a sign-in",
                reads: [.success(awaitingSignInStatus())],
                endsSession: true
            ),
            NodeLossRow(
                testDescription: "waiting for device approval",
                reads: [.success(awaitingApprovalStatus())],
                endsSession: true
            ),
            NodeLossRow(testDescription: "stopped", reads: [.success(stoppedStatus)], endsSession: true),
            NodeLossRow(
                testDescription: "two failed status reads in a row",
                reads: [.failure(unreachable), .failure(unreachable)],
                endsSession: true
            ),
            NodeLossRow(testDescription: "starting again", reads: [.success(startingStatus)], endsSession: false)
        ]
    )
    func nodeLossEndsTheTailnetSession(row: NodeLossRow) async throws {
        let clientKeys = [NoisePrivateKey(), NoisePrivateKey(), NoisePrivateKey()]
        let pairings = try clientKeys.indices.map { index in
            try PairedPeer(
                id: "client-\(index + 1)",
                name: ["Alex iPhone", "Alex iPad", "Studio Phone"][index],
                publicKey: clientKeys[index].publicKey,
                pairedAtUnixSeconds: 100 + Int64(index),
                tailnetNodeID: TailnetStableNodeID(validating: "CLIENTNODE\(index + 1)")
            )
        }
        let records = InMemoryPeerStore(initialPeers: pairings)
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(hostNode()),
            relaySources: everyLoopbackPort(from: tailnetClientAddress)
        )
        await driver.scriptWhois(
            TailscalePeerIdentity(nodeID: "CLIENTNODE1", loginName: "owner@example.com", isOnline: true),
            for: tailnetClientAddress
        )
        let host = try await PolicyHost.serve(driver: driver, records: records, arbiterStore: records)
        let sessionEnds = SessionEndWatch()
        await host.arbiter.setSessionEventHandler { event in
            if case .disconnected = event {
                await sessionEnds.markEnded()
            }
        }
        let client = ClientQuicTransport(clientStaticKey: clientKeys[0])
        _ = try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        let session = try #require(await host.arbiter.activeSessionID)
        await driver.gateStatusReads()
        let callsBeforeTheLoss = await driver.calls.count

        for read in row.reads {
            await driver.answerStatusRead(read)
        }
        if row.endsSession {
            await sessionEnds.untilEnded(within: .seconds(5))
        } else {
            await driver.untilStatusReadWaits()
        }

        #expect(await host.arbiter.activeSessionID == (row.endsSession ? nil : session))
        #expect(await sessionEnds.endedSessions == (row.endsSession ? 1 : 0))
        let callsAfterTheLoss = await driver.calls.dropFirst(callsBeforeTheLoss)
        #expect(callsAfterTheLoss.count { $0 == .closeRelays } == (row.endsSession ? 1 : 0))
        #expect(try await records.loadPeers() == pairings)

        await client.close()
        await host.tearDown()
    }
}

private actor SessionEndWatch {
    private(set) var endedSessions = 0

    func markEnded() {
        endedSessions += 1
    }

    func untilEnded(within limit: Duration) async {
        let deadline = ContinuousClock.now + limit
        while endedSessions == 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

private let tailnetClientAddress = "100.64.0.2"
private let unreachable = TailnetDriverError.library(code: 7, message: "control is unreachable")
private let stoppedStatus = TailnetNodeStatus(
    backendState: .stopped,
    signInURL: nil,
    selfNode: nil,
    homeRelayRegion: nil,
    peers: []
)
private let startingStatus = TailnetNodeStatus(
    backendState: .starting,
    signInURL: nil,
    selfNode: nil,
    homeRelayRegion: nil,
    peers: []
)

private func hostNode(keyExpiry: Date? = nil) throws -> TailnetSelf {
    try TailnetSelf(
        stableNodeID: TailnetStableNodeID(validating: "HOSTNODE1"),
        nodeName: .vetroNode(deviceName: "MacBook Pro"),
        account: TailnetAccount(
            loginName: "owner@example.com",
            tailnetName: "example.com",
            magicDNSSuffix: "tail1a2b.ts.net"
        ),
        addresses: ["100.64.0.1"],
        keyExpiry: keyExpiry
    )
}

private func runningStatus(_ node: TailnetSelf) -> TailnetNodeStatus {
    TailnetNodeStatus(backendState: .running, signInURL: nil, selfNode: node, homeRelayRegion: "lhr", peers: [])
}

private func keyExpiredStatus() throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .needsLogin,
        signInURL: nil,
        selfNode: hostNode(keyExpiry: Date(timeIntervalSince1970: 0)),
        homeRelayRegion: nil,
        peers: []
    )
}

private func awaitingApprovalStatus() throws -> TailnetNodeStatus {
    try TailnetNodeStatus(
        backendState: .needsMachineAuth,
        signInURL: nil,
        selfNode: hostNode(),
        homeRelayRegion: "lhr",
        peers: []
    )
}

private func awaitingSignInStatus() -> TailnetNodeStatus {
    TailnetNodeStatus(
        backendState: .needsLogin,
        signInURL: URL(string: "https://login.tailscale.com/a/1a2b3c"),
        selfNode: nil,
        homeRelayRegion: nil,
        peers: []
    )
}
