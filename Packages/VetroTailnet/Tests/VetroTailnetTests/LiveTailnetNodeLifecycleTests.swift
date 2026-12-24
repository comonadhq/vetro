import CryptoKit
import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing
import TransportCore

extension LiveTailnetNodeDriverTests {
    @Test("Two concurrent starts run one node, and stop then closes each node socket")
    func concurrentStartsRunOneNode() async throws {
        try await withTestControl { control, stateRoot in
            let driver = LiveTailnetNodeDriver(controlURL: control.url)
            let configuration = try nodeConfiguration(TailnetPair.hostName, stateRoot: stateRoot)
            let before = openIPDatagramSockets()

            async let first: Void = driver.start(configuration)
            async let second: Void = driver.start(configuration)
            try await first
            try await second
            let running = openIPDatagramSockets()
            await driver.stop()

            #expect(!running.isSubset(of: before))
            #expect(openIPDatagramSockets() == before)
        }
    }

    @Test("A stop while a start waits leaves the node stopped with each node socket closed")
    func stopDuringStartLeavesTheNodeStopped() async throws {
        try await withTestControl { control, stateRoot in
            let driver = LiveTailnetNodeDriver(controlURL: control.url)
            let configuration = try nodeConfiguration(TailnetPair.hostName, stateRoot: stateRoot)
            let before = openIPDatagramSockets()

            let starting = Task { try await driver.start(configuration) }
            try await awaitDirectory(configuration.stateDirectory)
            await driver.stop()
            try await starting.value

            await #expect(throws: TailnetDriverError.notStarted) { try await driver.status() }
            #expect(openIPDatagramSockets() == before)
        }
    }

    @Test("A state file sealed with a lost key fails the start as unreadable state until a reset starts a new node")
    func lostStateKeyFailsTheStartUntilAReset() async throws {
        try await withTestControl { control, stateRoot in
            let driver = LiveTailnetNodeDriver(controlURL: control.url)
            let sealed = try nodeConfiguration(TailnetPair.hostName, stateRoot: stateRoot)
            try await driver.start(sealed)
            let firstNode = try #require(await awaitRunningNode(driver))
            await driver.stop()
            let lostKey = TailnetNodeConfiguration(
                nodeName: sealed.nodeName,
                stateDirectory: sealed.stateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            )
            let tailnet = ClientTailnet(
                driver: driver,
                configuration: lostKey,
                renewStateKey: freshStateKey
            )

            var failedStart: TailnetNodeState?
            do throws(TailnetDriverError) {
                try await runFromStoredSignIn(tailnet)
            } catch {
                failedStart = ClientTailnet.state(afterFailedStart: error)
            }

            try await tailnet.resetState()
            try await runFromStoredSignIn(tailnet)
            let nextNode = try #require(await awaitRunningNode(driver))
            try await tailnet.apply(presence: .background, remoteAccessOn: true, hasStoredSignIn: true)

            #expect(failedStart == .failed(.stateUnreadable))
            #expect(nextNode.stableNodeID != firstNode.stableNodeID)
        }
    }
}

private func runFromStoredSignIn(_ tailnet: ClientTailnet) async throws(TailnetDriverError) {
    try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
}

private func awaitRunningNode(_ driver: LiveTailnetNodeDriver) async throws -> TailnetSelf? {
    try await awaitStatus(of: driver) { $0.backendState == .running && $0.selfNode != nil }.selfNode
}

private func awaitDirectory(_ directory: URL) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
        guard ContinuousClock.now < deadline else {
            throw TestControlFailure(description: "the node never made its state directory \(directory)")
        }
        try await Task.sleep(for: .milliseconds(1))
    }
}
