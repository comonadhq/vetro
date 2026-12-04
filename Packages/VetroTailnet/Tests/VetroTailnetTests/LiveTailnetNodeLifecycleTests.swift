import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing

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
