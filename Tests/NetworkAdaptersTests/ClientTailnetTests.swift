import CryptoKit
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Client Tailnet Node Lifecycle and Packet Path")
struct ClientTailnetTests {
    struct LifecycleRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let runsFirst: Bool
        let presence: TailnetAppPresence
        let remoteAccessOn: Bool
        let hasStoredSignIn: Bool
    }

    @Test(
        "Background, switch off or no sign-in opens 0 node sockets [control:tn-client-node-gate]",
        arguments: [
            LifecycleRow(
                testDescription: "background",
                runsFirst: true,
                presence: .background,
                remoteAccessOn: true,
                hasStoredSignIn: true
            ),
            LifecycleRow(
                testDescription: "switch off",
                runsFirst: true,
                presence: .foreground,
                remoteAccessOn: false,
                hasStoredSignIn: true
            ),
            LifecycleRow(
                testDescription: "foreground with no stored sign-in",
                runsFirst: false,
                presence: .foreground,
                remoteAccessOn: true,
                hasStoredSignIn: false
            )
        ]
    )
    func stoppedNodeKeepsNoSocketsAndKeepsSignIn(row: LifecycleRow) async throws {
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus())
        try await driver.scriptPacketPath(loopbackPort: 50001, for: Self.hostNodeID())
        let tailnet = ClientTailnet(driver: driver, configuration: Self.configuration(), polling: Self.slowPolling)
        if row.runsFirst {
            try await Self.runFromStoredSignIn(tailnet)
            _ = try await tailnet.dialEndpoint(for: Self.hostRoute(), stableNodeID: Self.hostNodeID())
            #expect(await driver.openNodeSockets == 2)
        }

        try await tailnet.apply(
            presence: row.presence,
            remoteAccessOn: row.remoteAccessOn,
            hasStoredSignIn: row.hasStoredSignIn
        )

        #expect(await driver.openNodeSockets == 0)
        #expect(await driver.calls.contains(.logout) == false)
        #expect(await driver.calls.contains {
            if case .start = $0 {
                true
            } else {
                false
            }
        } == row.runsFirst)
    }

    enum NodeCommand: Sendable {
        case signInWithNewName
        case restart
        case useAnotherAccount

        func run(on tailnet: ClientTailnet) async throws(TailnetDriverError) {
            switch self {
            case .signInWithNewName:
                try await tailnet.signIn(nodeName: .vetroNode(deviceName: "Studio Phone"))
            case .restart:
                try await tailnet.restart()
            case .useAnotherAccount:
                try await tailnet.useAnotherAccount()
            }
        }
    }

    struct InterruptedCommandRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let command: NodeCommand
        let held: FakeTailnetNodeDriver.HeldCall
        let presence: TailnetAppPresence
        let remoteAccessOn: Bool
    }

    @Test(
        "A stop that arrives while a sign-in, restart or account switch waits on the driver leaves the node stopped",
        arguments: [
            InterruptedCommandRow(
                testDescription: "account switch held in logout, then background",
                command: .useAnotherAccount,
                held: .logout,
                presence: .background,
                remoteAccessOn: true
            ),
            InterruptedCommandRow(
                testDescription: "restart held in stop, then background",
                command: .restart,
                held: .stop,
                presence: .background,
                remoteAccessOn: true
            ),
            InterruptedCommandRow(
                testDescription: "sign-in held in start, then switch off",
                command: .signInWithNewName,
                held: .start,
                presence: .foreground,
                remoteAccessOn: false
            )
        ]
    )
    func stopDuringCommandLeavesNodeStopped(row: InterruptedCommandRow) async throws {
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let tailnet = ClientTailnet(driver: driver, configuration: Self.configuration(), polling: Self.slowPolling)
        try await Self.runFromStoredSignIn(tailnet)
        await driver.holdNext(row.held)
        let command = Task { try? await row.command.run(on: tailnet) }
        await driver.untilHeld()

        try await tailnet.apply(
            presence: row.presence,
            remoteAccessOn: row.remoteAccessOn,
            hasStoredSignIn: true
        )
        await driver.releaseHeld()
        await command.value

        var states = await tailnet.stateUpdates().makeAsyncIterator()
        #expect(await driver.openNodeSockets == 0)
        #expect(await states.next() == .stopped)
    }

    @Test("A sign-in URL that a start from the stored sign-in opens shows as expired until the user asks to sign in")
    func unrequestedSignInURLShowsAnExpiredSignIn() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let driver = FakeTailnetNodeDriver(status: TailnetNodeStatus(
            backendState: .needsLogin,
            signInURL: signInURL,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        ))
        let configuration = Self.configuration()
        let tailnet = ClientTailnet(driver: driver, configuration: configuration, polling: Self.slowPolling)
        try await Self.runFromStoredSignIn(tailnet)
        var states = await tailnet.stateUpdates().makeAsyncIterator()

        #expect(await states.next() == .signedOut(.keyExpired))
        try await tailnet.signIn(nodeName: configuration.nodeName)
        #expect(await states.next() == .awaitingLogin(signInURL, reason: .notSignedIn))
    }

    @Test("A running node dials 127.0.0.1 on the packet path port, by stable node ID first, then by MagicDNS name")
    func runningNodeDialsLoopbackPacketPath() async throws {
        let renamedHostID = try TailnetStableNodeID(validating: "nStudio2CNTRL")
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus(hostPeerID: renamedHostID))
        try await driver.scriptPacketPath(loopbackPort: 50001, for: Self.hostNodeID())
        await driver.scriptPacketPath(loopbackPort: 50002, for: renamedHostID)
        let tailnet = ClientTailnet(driver: driver, configuration: Self.configuration(), polling: Self.slowPolling)
        try await Self.runFromStoredSignIn(tailnet)

        let bySavedID = try await tailnet.dialEndpoint(for: Self.hostRoute(), stableNodeID: Self.hostNodeID())
        let byName = try await tailnet.dialEndpoint(
            for: Self.hostRoute(),
            stableNodeID: TailnetStableNodeID(validating: "nGone9CNTRL")
        )

        #expect(bySavedID == QuicDialEndpoint(host: "127.0.0.1", port: 50001))
        #expect(byName == QuicDialEndpoint(host: "127.0.0.1", port: 50002))
    }

    @Test("A tailnet route is not dialable and opens no packet path while the node does not run")
    func stoppedNodeIsNotDialable() async throws {
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus())
        try await driver.scriptPacketPath(loopbackPort: 50001, for: Self.hostNodeID())
        let tailnet = ClientTailnet(driver: driver, configuration: Self.configuration(), polling: Self.slowPolling)
        try await tailnet.apply(presence: .background, remoteAccessOn: true, hasStoredSignIn: true)

        let endpoint = try await tailnet.dialEndpoint(for: Self.hostRoute(), stableNodeID: Self.hostNodeID())

        #expect(endpoint == nil)
        #expect(await driver.calls.contains {
            if case .openPacketPath = $0 {
                true
            } else {
                false
            }
        } == false)
    }

    @Test("With no stored sign-in, sign-in starts the node with the typed name, and nothing with Remote access off")
    func signInStartsOnlyWithRemoteAccessOnWithTypedName() async throws {
        let typedName = try TailnetNodeName(validating: "studio-phone-vetro")
        let offDriver = FakeTailnetNodeDriver()
        let offTailnet = ClientTailnet(
            driver: offDriver,
            configuration: Self.configuration(),
            polling: Self.slowPolling
        )
        try await offTailnet.apply(presence: .foreground, remoteAccessOn: false, hasStoredSignIn: true)
        await #expect(throws: TailnetDriverError.notStarted) {
            try await offTailnet.signIn(nodeName: typedName)
        }
        #expect(await offDriver.openNodeSockets == 0)

        let driver = FakeTailnetNodeDriver()
        let configuration = Self.configuration()
        let tailnet = ClientTailnet(driver: driver, configuration: configuration, polling: Self.slowPolling)
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: false)
        try await tailnet.signIn(nodeName: typedName)

        let renamed = TailnetNodeConfiguration(
            nodeName: typedName,
            stateDirectory: configuration.stateDirectory,
            stateKey: configuration.stateKey
        )
        let calls = await driver.calls
        let renamedStart = try #require(calls.lastIndex(of: .start(renamed)))
        #expect(calls[renamedStart...].contains(.beginInteractiveLogin))
    }

    @Test("The status snapshot gives the node account and each peer path while running, and nothing while stopped")
    func statusSnapshotWhileRunning() async throws {
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let tailnet = ClientTailnet(driver: driver, configuration: Self.configuration(), polling: Self.slowPolling)
        #expect(try await tailnet.statusSnapshot() == nil)

        try await Self.runFromStoredSignIn(tailnet)
        let snapshot = try #require(try await tailnet.statusSnapshot())

        #expect(snapshot.node.account.loginName == "alex@example.com")
        #expect(snapshot.homeRelayRegion == "lhr")
        #expect(try snapshot.peers == [
            TailnetPeerSnapshot(
                stableNodeID: Self.hostNodeID(),
                dnsName: "studio-vetro.tail1a2b3.ts.net.",
                path: .direct
            )
        ])
    }

    private static let slowPolling = TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))

    private static func runFromStoredSignIn(_ tailnet: ClientTailnet) async throws(TailnetDriverError) {
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
    }

    private static func hostNodeID() throws -> TailnetStableNodeID {
        try TailnetStableNodeID(validating: "nStudio1CNTRL")
    }

    private static func hostRoute() throws -> TailnetRoute {
        try TailnetRoute.parse("ts://studio-vetro.tail1a2b3.ts.net")
    }

    private static func configuration() -> TailnetNodeConfiguration {
        TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
            stateDirectory: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("client-tailnet"),
            stateKey: SymmetricKey(size: .bits256)
        )
    }

    private static func runningStatus(hostPeerID: TailnetStableNodeID? = nil) throws -> TailnetNodeStatus {
        try TailnetNodeStatus(
            backendState: .running,
            signInURL: nil,
            selfNode: TailnetSelf(
                stableNodeID: TailnetStableNodeID(validating: "nPhone1CNTRL"),
                nodeName: .vetroNode(deviceName: "iPhone 17 Pro"),
                account: TailnetAccount(
                    loginName: "alex@example.com",
                    tailnetName: "example.com",
                    magicDNSSuffix: "tail1a2b3.ts.net"
                ),
                addresses: ["100.80.12.20"],
                keyExpiry: nil
            ),
            homeRelayRegion: "lhr",
            peers: [
                TailnetPeerStatus(
                    stableNodeID: hostPeerID ?? hostNodeID(),
                    hostName: "studio",
                    dnsName: "studio-vetro.tail1a2b3.ts.net.",
                    pathInput: TailnetPeerPathInput(
                        isOnline: true,
                        currentAddress: "203.0.113.7:41641",
                        peerRelayAddress: nil,
                        isActive: true
                    ),
                    lastPing: nil
                )
            ]
        )
    }
}

extension ClientTailnetTests {
    @Test("A dial scope end closes each packet path that no transport took, and each path that opens after the end")
    func dialScopeEndClosesEachUntakenPath() async throws {
        let (tailnet, driver) = try await Self.runningTailnetWithHostPath()
        let dials = try Self.dialScope(on: tailnet)
        let route = try Self.hostRoute()
        let probe = try #require(await dials.dialEndpoint(for: route))
        let check = try #require(await dials.dialEndpoint(for: route))
        #expect(await driver.openPacketPathPorts == [probe.port, check.port])

        await dials.end()
        let late = await dials.dialEndpoint(for: route)

        #expect(late == nil)
        #expect(await driver.openPacketPathPorts.isEmpty)
        #expect(await driver.calls.contains(.closePacketPath(port: 50003)))
    }

    @Test("A transport keeps the packet path it dials past the scope end and closes it at its next dial")
    func transportPathOutlivesTheScopeUntilItsNextDial() async throws {
        let (tailnet, driver) = try await Self.runningTailnetWithHostPath()
        let dials = try Self.dialScope(on: tailnet)
        let route = try Self.hostRoute()
        let session = try #require(await dials.dialEndpoint(for: route))
        let transportPath = dials.transportPath()
        await transportPath.use(session)

        await dials.end()
        #expect(await driver.openPacketPathPorts == [session.port])

        await transportPath.use(nil)
        #expect(await driver.openPacketPathPorts.isEmpty)
    }

    @Test("A rename after Sign Out keeps the node stopped")
    func renameAfterSignOutKeepsTheNodeStopped() async throws {
        let driver = try FakeTailnetNodeDriver(status: Self.runningStatus())
        let tailnet = ClientTailnet(driver: driver, configuration: Self.configuration(), polling: Self.slowPolling)
        try await Self.runFromStoredSignIn(tailnet)
        try await tailnet.signOut()

        try await tailnet.rename(to: .vetroNode(deviceName: "Studio Phone"))

        let calls = await driver.calls
        let logout = try #require(calls.firstIndex(of: .logout))
        #expect(await driver.openNodeSockets == 0)
        #expect(Array(calls[logout...]) == [.logout, .stop])
    }

    @Test("After a sign-in reaches Running, a later expiry with a sign-in URL and no local node shows Renew")
    func expiryAfterASignInShowsRenew() async throws {
        let signInURL = try #require(URL(string: "https://login.tailscale.com/a/1a2b3c"))
        let expiryURL = try #require(URL(string: "https://login.tailscale.com/a/4d5e6f"))
        let running = try Self.runningStatus()
        let node = try #require(running.selfNode)
        let driver = FakeTailnetNodeDriver(status: Self.awaitingSignInStatus(signInURL))
        let configuration = Self.configuration()
        let tailnet = ClientTailnet(driver: driver, configuration: configuration, polling: Self.slowPolling)
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: false)
        try await tailnet.signIn(nodeName: configuration.nodeName)
        var states = await tailnet.stateUpdates().makeAsyncIterator()
        #expect(await states.next() == .awaitingLogin(signInURL, reason: .notSignedIn))

        await driver.scriptStatus(running)
        try await tailnet.restart()
        #expect(await Self.next(skipping: .stopped, from: &states) == .running(node))
        await driver.scriptStatus(Self.awaitingSignInStatus(expiryURL))
        try await tailnet.restart()
        let afterExpiry = await Self.next(skipping: .stopped, from: &states)

        #expect(afterExpiry == .signedOut(.keyExpired))
    }

    @Test(
        "A path that opens slowly does not hold a cancelled dial, and it closes later [control:tailnet-dial-cancel]",
        .timeLimit(.minutes(1))
    )
    func slowPathDoesNotHoldACancelledDial() async throws {
        let opened = DispatchSemaphore(value: 0)
        let hasStarted = Mutex(false)
        let closed = Mutex(0)
        let endpoint = QuicDialEndpoint(host: "127.0.0.1", port: 9)
        let scope = TailnetDialScope(
            resolve: { _ in
                hasStarted.withLock { $0 = true }
                return await withCheckedContinuation { continuation in
                    DispatchQueue.global().async {
                        opened.wait()
                        continuation.resume(returning: endpoint)
                    }
                }
            },
            close: { _ in closed.withLock { $0 += 1 } }
        )
        let route = try TailnetRoute(magicDNSName: "studio-mac.tail1234.ts.net")
        let dial = Task { await scope.dialEndpoint(for: route) }
        while !hasStarted.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let start = ContinuousClock.now
        dial.cancel()
        #expect(await dial.value == nil)
        #expect(ContinuousClock.now - start < .seconds(20))
        await scope.end()
        opened.signal()
        while closed.withLock({ $0 }) == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func awaitingSignInStatus(_ signInURL: URL) -> TailnetNodeStatus {
        TailnetNodeStatus(
            backendState: .needsLogin,
            signInURL: signInURL,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        )
    }

    private static func next(
        skipping skipped: TailnetNodeState,
        from states: inout AsyncStream<TailnetNodeState>.Iterator
    ) async -> TailnetNodeState? {
        while let state = await states.next() {
            if state != skipped {
                return state
            }
        }
        return nil
    }

    private static func runningTailnetWithHostPath() async throws -> (ClientTailnet, FakeTailnetNodeDriver) {
        let driver = try FakeTailnetNodeDriver(status: runningStatus())
        try await driver.scriptPacketPath(loopbackPort: 50001, for: hostNodeID())
        let tailnet = ClientTailnet(driver: driver, configuration: configuration(), polling: slowPolling)
        try await runFromStoredSignIn(tailnet)
        return (tailnet, driver)
    }

    private static func dialScope(on tailnet: ClientTailnet) throws -> TailnetDialScope {
        let hostID = try hostNodeID()
        return TailnetDialScope(
            resolve: { await tailnet.dialEndpoint(for: $0, stableNodeID: hostID) },
            close: { await tailnet.closeDialEndpoint($0) }
        )
    }
}
