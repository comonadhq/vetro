import CryptoKit
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Node Rename")
struct TailnetRenameTests {
    private static let slowPolling = TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))

    @Test("A Host rename restarts a serving node with the new name, and a node that does not serve starts no node")
    func hostRenameRestartsOnlyAServingNode() async throws {
        let configuration = Self.configuration(deviceName: "MacBook Pro")
        let renamed = try Self.renamed(configuration, to: "studio-vetro")
        let serving = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let servingTailnet = HostTailnet(driver: serving, configuration: configuration, polling: Self.slowPolling)
        let arbiter = HostSessionArbiter(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        try await servingTailnet.serve(quicLoopbackPort: 50100, arbiter: arbiter)
        let idle = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let idleTailnet = HostTailnet(driver: idle, configuration: configuration, polling: Self.slowPolling)

        let servedCalls = await serving.calls.count
        try await servingTailnet.rename(to: renamed.nodeName)
        try await idleTailnet.rename(to: renamed.nodeName)
        let idleCallsAfterRename = await idle.calls
        try await idleTailnet.serve(quicLoopbackPort: 50101, arbiter: arbiter)

        let restart = await Array(serving.calls.dropFirst(servedCalls))
        let stop = try #require(restart.firstIndex(of: .stop))
        let start = try #require(restart.firstIndex(of: .start(renamed)))
        #expect(stop < start)
        #expect(idleCallsAfterRename.isEmpty)
        #expect(await idle.calls.first == .start(renamed))
        await servingTailnet.stopServing()
        await idleTailnet.stopServing()
    }

    @Test(
        "A Host rename while a relay start waits gives the restarted node a relay on the loopback port",
        .timeLimit(.minutes(1))
    )
    func hostRenameGivesTheRestartedNodeItsRelay() async throws {
        let configuration = Self.configuration(deviceName: "MacBook Pro")
        let renamed = try Self.renamed(configuration, to: "studio-vetro")
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let tailnet = HostTailnet(driver: driver, configuration: configuration, polling: Self.slowPolling)
        let arbiter = HostSessionArbiter(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        try await tailnet.serve(quicLoopbackPort: 50100, arbiter: arbiter)
        try await driver.scriptStatus(Self.runningStatus(addresses: ["100.64.0.1", "fd7a:115c:a1e0::1"]))
        await driver.holdNext(.startRelay)
        try await tailnet.signIn()
        await driver.untilHeld()

        try await tailnet.rename(to: renamed.nodeName)
        await driver.releaseHeld()

        let calls = await driver.calls
        let restart = try #require(calls.lastIndex(of: .start(renamed)))
        let relay = FakeTailnetNodeDriver.Call.startRelay(tailnetPort: TailnetRoute.vetroPort, loopbackPort: 50100)
        #expect(calls[restart...].contains(relay))
        await tailnet.stopServing()
    }

    @Test(
        "A Client rename restarts a started node with the new name, and a stopped node starts with it at the next run"
    )
    func clientRenameRestartsOnlyAStartedNode() async throws {
        let configuration = Self.configuration(deviceName: "iPhone 17 Pro")
        let renamed = try Self.renamed(configuration, to: "studio-phone-vetro")
        let started = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let startedTailnet = ClientTailnet(driver: started, configuration: configuration, polling: Self.slowPolling)
        try await Self.run(startedTailnet)
        let stopped = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let stoppedTailnet = ClientTailnet(driver: stopped, configuration: configuration, polling: Self.slowPolling)

        let startedCalls = await started.calls.count
        try await startedTailnet.rename(to: renamed.nodeName)
        try await stoppedTailnet.rename(to: renamed.nodeName)
        let stoppedCallsAfterRename = await stopped.calls
        try await Self.run(stoppedTailnet)

        let restart = await Array(started.calls.dropFirst(startedCalls))
        let stop = try #require(restart.firstIndex(of: .stop))
        let start = try #require(restart.firstIndex(of: .start(renamed)))
        #expect(stop < start)
        #expect(stoppedCallsAfterRename.contains(.start(renamed)) == false)
        #expect(await stopped.calls.contains(.start(renamed)))
    }

    private static func run(_ tailnet: ClientTailnet) async throws(TailnetDriverError) {
        try await tailnet.apply(tier: .personal, presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
    }

    private static func configuration(deviceName: String) -> TailnetNodeConfiguration {
        TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: deviceName),
            stateDirectory: FileManager.default.temporaryDirectory.appending(path: "tailnet-rename-\(UUID())"),
            stateKey: SymmetricKey(size: .bits256)
        )
    }

    private static func renamed(
        _ configuration: TailnetNodeConfiguration,
        to name: String
    ) throws -> TailnetNodeConfiguration {
        try TailnetNodeConfiguration(
            nodeName: TailnetNodeName(validating: name),
            stateDirectory: configuration.stateDirectory,
            stateKey: configuration.stateKey
        )
    }

    private static func runningStatus(addresses: [String] = ["100.64.0.1"]) throws -> TailnetNodeStatus {
        try TailnetNodeStatus(
            backendState: .running,
            signInURL: nil,
            selfNode: TailnetSelf(
                stableNodeID: TailnetStableNodeID(validating: "nStudio1CNTRL"),
                nodeName: .vetroNode(deviceName: "MacBook Pro"),
                account: TailnetAccount(
                    loginName: "owner@example.com",
                    tailnetName: "example.com",
                    magicDNSSuffix: "tail1a2b3.ts.net"
                ),
                addresses: addresses,
                keyExpiry: nil
            ),
            homeRelayRegion: "lhr",
            peers: []
        )
    }
}
