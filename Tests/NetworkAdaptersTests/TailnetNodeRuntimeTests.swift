import CryptoKit
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Node State Reset and Stop Order")
struct TailnetNodeRuntimeTests {
    private static let slowPolling = TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))

    @Test("A state reset stops the node, empties its state directory and leaves the node signed out")
    func stateResetEmptiesTheStateDirectoryAndSignsOut() async throws {
        let stateDirectory = FileManager.default.temporaryDirectory
            .appending(path: "vetro-node-reset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: false)
        try Data("VTS1 sealed with a lost key".utf8).write(to: stateDirectory.appending(path: "vetro-node.state"))
        let driver = FakeTailnetNodeDriver()
        let tailnet = HostTailnet(
            driver: driver,
            configuration: Self.configuration(stateDirectory: stateDirectory),
            polling: Self.slowPolling
        )

        try await tailnet.resetState()

        var states = await tailnet.stateUpdates().makeAsyncIterator()
        #expect(await states.next() == .signedOut(.notSignedIn))
        #expect(try FileManager.default.contentsOfDirectory(atPath: stateDirectory.path(percentEncoded: false)).isEmpty)
        #expect(await driver.calls == [.stop])
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A stop that ends after a newer start keeps the state of that start")
    func lateStopKeepsTheStateOfANewerStart() async throws {
        let node = try TailnetSelf(
            stableNodeID: TailnetStableNodeID(validating: "HOSTNODE1"),
            nodeName: .vetroNode(deviceName: "MacBook Pro"),
            account: TailnetAccount(
                loginName: "owner@example.com",
                tailnetName: "example.com",
                magicDNSSuffix: "tail1a2b.ts.net"
            ),
            addresses: ["100.64.0.1"],
            keyExpiry: nil
        )
        let driver = FakeTailnetNodeDriver(status: TailnetNodeStatus(
            backendState: .running,
            signInURL: nil,
            selfNode: node,
            homeRelayRegion: nil,
            peers: []
        ))
        let runtime = TailnetNodeRuntime(
            driver: driver,
            configuration: Self.configuration(stateDirectory: FileManager.default.temporaryDirectory),
            polling: Self.slowPolling
        )
        try await runtime.start()
        await driver.holdNext(.stop)
        let stopping = Task { await runtime.stop() }
        await driver.untilHeld()

        try await runtime.start()
        await driver.releaseHeld()
        await stopping.value

        let state = await runtime.state
        #expect(state == .running(node))
    }

    private static func configuration(stateDirectory: URL) -> TailnetNodeConfiguration {
        TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "MacBook Pro"),
            stateDirectory: stateDirectory,
            stateKey: SymmetricKey(size: .bits256)
        )
    }
}
