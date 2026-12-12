import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import Testing
import TransportCore

@Suite("Test control sign-in and rename", .serialized, .timeLimit(.minutes(3)))
struct TestControlAuthTests {
    @Test("A new node waits on an /a/<code> sign-in URL until the test completes that path, then runs")
    func newNodeWaitsOnTheSignInPathUntilItCompletes() async throws {
        try await withTestControl(requiringSignIn: true) { control, stateRoot in
            let configuration = try nodeConfiguration(TailnetPair.hostName, stateRoot: stateRoot)
            try await withStartedNode(configuration, control: control) { driver in
                let waiting = try await awaitStatus(of: driver) { $0.signInURL != nil || $0.backendState == .running }
                try await Task.sleep(for: .seconds(1))
                let held = try await driver.status()
                let signInURL = try #require(waiting.signInURL)
                try await control.completeSignIn(signInURL)
                _ = try await awaitRunning(driver)

                #expect(waiting.backendState == .needsLogin)
                #expect(waiting.selfNode == nil)
                #expect(signInURL.path().wholeMatch(of: /\/a\/[0-9a-f]+/) != nil)
                #expect(signInURL.query() == nil && signInURL.fragment() == nil)
                #expect(signInURL.scheme == "https")
                #expect(signInURL.host() == "login.tailscale.com")
                #expect(held.backendState == .needsLogin)
                #expect(held.signInURL == signInURL)
            }
        }
    }

    @Test("A node restarted on its state with a new host name reads that name with the same stable node ID")
    func restartWithANewHostNameKeepsTheStableNodeID() async throws {
        try await withTestControl { control, stateRoot in
            let first = try nodeConfiguration(TailnetPair.hostName, stateRoot: stateRoot)
            let renamed = try TailnetNodeConfiguration(
                nodeName: TailnetNodeName(validating: "studio-vetro"),
                stateDirectory: first.stateDirectory,
                stateKey: first.stateKey
            )

            let before = try await withStartedNode(first, control: control, body: awaitRunning)
            let after = try await withStartedNode(renamed, control: control, body: awaitRunning)

            #expect(before.nodeName == first.nodeName)
            #expect(after.nodeName == renamed.nodeName)
            #expect(after.stableNodeID == before.stableNodeID)
        }
    }
}

private func withStartedNode<Value>(
    _ configuration: TailnetNodeConfiguration,
    control: TestControl,
    body: (LiveTailnetNodeDriver) async throws -> Value
) async throws -> Value {
    let driver = LiveTailnetNodeDriver(controlURL: control.url)
    do {
        try await driver.start(configuration)
        let value = try await body(driver)
        await driver.stop()
        return value
    } catch {
        await driver.stop()
        throw error
    }
}
