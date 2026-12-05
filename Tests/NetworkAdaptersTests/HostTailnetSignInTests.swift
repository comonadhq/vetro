import CryptoKit
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Host Tailnet Sign-In and Sign-Out Against a Stop")
struct HostTailnetSignInTests {
    enum NodeCommand: Sendable {
        case signIn
        case signOut

        func run(on tailnet: HostTailnet) async throws {
            switch self {
            case .signIn:
                try await tailnet.signIn()
            case .signOut:
                try await tailnet.signOut(pairings: InMemoryPeerStore())
            }
        }
    }

    struct InterruptedCommandRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let command: NodeCommand
        let held: FakeTailnetNodeDriver.HeldCall
        let expected: TailnetNodeState
    }

    @Test(
        "A stop that arrives while a sign-in waits on the driver leaves the node stopped, and a sign-out still ends",
        arguments: [
            InterruptedCommandRow(
                testDescription: "sign-in held in start",
                command: .signIn,
                held: .start,
                expected: .stopped
            ),
            InterruptedCommandRow(
                testDescription: "sign-in held in the login request",
                command: .signIn,
                held: .beginInteractiveLogin,
                expected: .stopped
            ),
            InterruptedCommandRow(
                testDescription: "sign-out held in logout",
                command: .signOut,
                held: .logout,
                expected: .signedOut(.notSignedIn)
            )
        ]
    )
    func stopDuringSignInOrSignOutLeavesNodeStopped(row: InterruptedCommandRow) async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let driver = FakeTailnetNodeDriver(status: TailnetNodeStatus(
            backendState: .needsLogin,
            signInURL: signInURL,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))
        let stateDirectory = try makeStateDirectory()
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "MacBook Pro"),
                stateDirectory: stateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )
        await driver.holdNext(row.held)
        let command = Task { try? await row.command.run(on: tailnet) }
        await driver.untilHeld()

        await tailnet.stopServing()
        await driver.releaseHeld()
        await command.value

        var states = await tailnet.stateUpdates().makeAsyncIterator()
        let shown = await states.next()
        #expect(shown == row.expected)
        try FileManager.default.removeItem(at: stateDirectory)
    }
}
