import CryptoKit
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Tailnet Sign Out on the Host and the Client", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct TailnetSignOutTests {
    enum SessionRoute: Sendable {
        case tailnet
        case lan
    }

    struct HostSignOutRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let route: SessionRoute
        let logoutFailure: TailnetDriverError?
        let keepsSession: Bool
        let expectedError: TailnetSignOutError?
    }

    struct HeldReconnectRow: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let heldCall: NodeIDWriteGatedStore.HeldCall
        let signOutEndsWhileHeld: Bool
    }

    @Test(
        "Host Sign Out ends a tailnet Session before logout, keeps a LAN Session, removes state files and node IDs",
        arguments: [
            HostSignOutRow(
                testDescription: "tailnet Session, logout reaches control",
                route: .tailnet,
                logoutFailure: nil,
                keepsSession: false,
                expectedError: nil
            ),
            HostSignOutRow(
                testDescription: "tailnet Session, offline logout",
                route: .tailnet,
                logoutFailure: offlineLogout,
                keepsSession: false,
                expectedError: .logoutFailed(offlineLogout)
            ),
            HostSignOutRow(
                testDescription: "LAN Session, logout reaches control",
                route: .lan,
                logoutFailure: nil,
                keepsSession: true,
                expectedError: nil
            )
        ]
    )
    func hostSignOut(row: HostSignOutRow) async throws {
        let stateDirectory = try makeStateDirectory()
        let clientKeys = [NoisePrivateKey(), NoisePrivateKey(), NoisePrivateKey()]
        let records = try InMemoryPeerStore(initialPeers: clientKeys.indices.map { index in
            try pairing(clientKeys[index], index: index).withNodeID(
                TailnetStableNodeID(validating: "CLIENTNODE\(index + 1)")
            )
        })
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: tailnetClientAddress)
        )
        await driver.scriptWhois(
            TailscalePeerIdentity(nodeID: "CLIENTNODE1", loginName: "owner@example.com", isOnline: true),
            for: tailnetClientAddress
        )
        if let logoutFailure = row.logoutFailure {
            await driver.scriptLogoutFailure(logoutFailure)
        }
        let host = try await PolicyHost.serve(
            driver: driver,
            records: records,
            arbiterStore: records,
            stateDirectory: stateDirectory
        )
        let lanServer = HostQuicServer(arbiter: host.arbiter)
        let lanPort = try await lanServer.listen()
        let client = ClientQuicTransport(clientStaticKey: clientKeys[0])
        let port = row.route == .tailnet ? host.relayPort : lanPort
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: host.hostKey.publicKey)
        let session = try #require(await host.arbiter.activeSessionID)
        await driver.holdNext(.logout)

        let signingOut = Task { () async -> TailnetSignOutError? in
            do throws(TailnetSignOutError) {
                try await host.tailnet.signOut(pairings: records)
                return nil
            } catch {
                return error
            }
        }
        await driver.untilHeld()
        let sessionDuringLogout = await host.arbiter.activeSessionID
        await driver.releaseHeld()

        #expect(await signingOut.value == row.expectedError)
        #expect(sessionDuringLogout == (row.keepsSession ? session : nil))
        #expect(await host.arbiter.activeSessionID == (row.keepsSession ? session : nil))
        #expect(try stateFiles(in: stateDirectory).isEmpty)
        #expect(await driver.openNodeSockets == 0)
        #expect(try await records.loadPeers() == clientKeys.indices.map { pairing(clientKeys[$0], index: $0) })

        await client.close()
        await lanServer.stop()
        await host.tearDown()
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test(
        "A tailnet reconnect in progress at Host Sign Out leaves 0 node IDs and no tailnet Session",
        arguments: [
            HeldReconnectRow(
                testDescription: "the node ID save is in flight, so Sign Out waits for it",
                heldCall: .nodeIDWrite,
                signOutEndsWhileHeld: false
            ),
            HeldReconnectRow(
                testDescription: "the node ID save starts after Sign Out, so it fails its check",
                heldCall: .peerLoad,
                signOutEndsWhileHeld: true
            )
        ]
    )
    func reconnectInProgressAtHostSignOut(row: HeldReconnectRow) async throws {
        let stateDirectory = try makeStateDirectory()
        let clientKey = NoisePrivateKey()
        let records = InMemoryPeerStore(initialPeers: [pairing(clientKey, index: 0)])
        let store = NodeIDWriteGatedStore(records: records, holding: row.heldCall)
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1"),
            relaySources: everyLoopbackPort(from: tailnetClientAddress)
        )
        await driver.scriptWhois(
            TailscalePeerIdentity(nodeID: "CLIENTNODE1", loginName: "owner@example.com", isOnline: true),
            for: tailnetClientAddress
        )
        let host = try await PolicyHost.serve(
            driver: driver,
            records: records,
            arbiterStore: store,
            stateDirectory: stateDirectory
        )
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let reconnect = Task {
            try await client.connect(host: "127.0.0.1", port: host.relayPort, hostPublicKey: host.hostKey.publicKey)
        }
        await store.waitUntilHeld()

        let signOutEnd = SignOutEnd()
        let signingOut = Task { () async -> TailnetSignOutError? in
            let failure: TailnetSignOutError?
            do throws(TailnetSignOutError) {
                try await host.tailnet.signOut(pairings: store)
                failure = nil
            } catch {
                failure = error
            }
            await signOutEnd.markEnded()
            return failure
        }
        let endedWhileHeld = await signOutEnd.hasEnded(within: .milliseconds(row.signOutEndsWhileHeld ? 500 : 100))
        await store.releaseAndWaitUntilFinished()
        _ = await reconnect.result

        #expect(await signingOut.value == nil)
        #expect(endedWhileHeld == row.signOutEndsWhileHeld)
        #expect(try await records.loadPeers() == [pairing(clientKey, index: 0)])
        #expect(await host.arbiter.activeSessionID == nil)

        await client.close()
        await host.tearDown()
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A Host Sign Out that starts while a Rename closes relays removes the state files and stops the node")
    func hostSignOutDuringRename() async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "HOSTNODE1")
        )
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "MacBook Pro"),
                stateDirectory: stateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )
        let arbiter = HostSessionArbiter(hostStaticKey: NoisePrivateKey(), peerStore: InMemoryPeerStore())
        try await tailnet.serve(quicLoopbackPort: 50100, arbiter: arbiter)
        let renamed = try TailnetNodeName(validating: "studio-vetro")
        await driver.holdNext(.closeRelays)
        let renaming = Task {
            try await tailnet.rename(to: renamed)
        }
        await driver.untilHeld(.closeRelays)
        await driver.holdNext(.stop)
        let signingOut = Task { () async -> TailnetSignOutError? in
            do throws(TailnetSignOutError) {
                try await tailnet.signOut(pairings: InMemoryPeerStore())
                return nil
            } catch {
                return error
            }
        }
        await driver.untilHeld(.stop)

        await driver.releaseHeld(.closeRelays)
        _ = await renaming.result
        await driver.releaseHeld(.stop)

        #expect(await signingOut.value == nil)
        #expect(try stateFiles(in: stateDirectory).isEmpty)
        #expect(await driver.openNodeSockets == 0)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A stopped Host with saved state opens its node with no relay, logs out once and removes the state files")
    func stoppedHostSignOut() async throws {
        let stateDirectory = try makeStateDirectory()
        let configuration = TailnetNodeConfiguration(
            nodeName: .vetroNode(deviceName: "MacBook Pro"),
            stateDirectory: stateDirectory,
            stateKey: SymmetricKey(size: .bits256)
        )
        let driver = FakeTailnetNodeDriver()
        let tailnet = HostTailnet(
            driver: driver,
            configuration: configuration,
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )

        await #expect(throws: Never.self) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }

        #expect(await driver.calls == [.start(configuration), .logout, .stop])
        #expect(try stateFiles(in: stateDirectory).isEmpty)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("Client Sign Out closes each packet path, stops the node and removes each state file, also offline")
    func clientSignOutAlsoOffline() async throws {
        let stateDirectory = try makeStateDirectory()
        let hostNode = try TailnetStableNodeID(validating: "HOSTNODE1")
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "CLIENTNODE1")
        )
        await driver.scriptPacketPath(loopbackPort: 50000, for: hostNode)
        await driver.scriptLogoutFailure(offlineLogout)
        let tailnet = ClientTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "Alex iPhone"),
                stateDirectory: stateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)
        _ = try await driver.openPacketPath(to: hostNode)

        await #expect(throws: TailnetSignOutError.logoutFailed(offlineLogout)) {
            try await tailnet.signOut()
        }

        var states = await tailnet.stateUpdates().makeAsyncIterator()
        #expect(await states.next() == .signedOut(.notSignedIn))
        #expect(await driver.openPacketPathPorts.isEmpty)
        #expect(await driver.openNodeSockets == 0)
        #expect(try stateFiles(in: stateDirectory).isEmpty)
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A Sign Out whose state files stay ends in a failed state, not Running")
    func signOutWithStateFilesThatStay() async throws {
        let unreadableStateDirectory = FileManager.default.temporaryDirectory
            .appending(path: "vetro-sign-out-file-\(UUID().uuidString)")
        try Data("not a directory".utf8).write(to: unreadableStateDirectory)
        let driver = try FakeTailnetNodeDriver(
            status: runningStatus(signer: "owner@example.com", hostNode: "CLIENTNODE1")
        )
        let tailnet = ClientTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "Alex iPhone"),
                stateDirectory: unreadableStateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )
        try await tailnet.apply(presence: .foreground, remoteAccessOn: true, hasStoredSignIn: true)

        await #expect(throws: TailnetSignOutError.stateFilesRemain(.stateUnreadable)) {
            try await tailnet.signOut()
        }

        var states = await tailnet.stateUpdates().makeAsyncIterator()
        let stateAfterSignOut = await states.next()
        #expect(stateAfterSignOut == .failed(.stateUnreadable))
        try FileManager.default.removeItem(at: unreadableStateDirectory)
    }
}

extension TailnetSignOutTests {
    @Test("A second Sign Out after an offline logout opens no fresh node and keeps the logout warning")
    func secondSignOutAfterAnOfflineLogoutOpensNoFreshNode() async throws {
        let stateDirectory = try makeStateDirectory()
        let driver = FakeTailnetNodeDriver()
        await driver.scriptLogoutFailure(offlineLogout)
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "MacBook Pro"),
                stateDirectory: stateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )
        await #expect(throws: TailnetSignOutError.logoutFailed(offlineLogout)) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }
        let callsBeforeRetry = await driver.calls.count
        await driver.scriptLogoutFailure(nil)

        await #expect(throws: TailnetSignOutError.logoutFailed(.notStarted)) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }
        let retryCalls = await Array(driver.calls.dropFirst(callsBeforeRetry))

        #expect(retryCalls == [.stop])
        try FileManager.default.removeItem(at: stateDirectory)
    }

    @Test("A Sign Out with only an OS hidden file in the state folder opens no fresh node and keeps the logout warning")
    func signOutWithOnlyAHiddenFileOpensNoFreshNode() async throws {
        let stateDirectory = FileManager.default.temporaryDirectory
            .appending(path: "vetro-sign-out-hidden-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: false)
        try Data("Finder view settings".utf8).write(to: stateDirectory.appending(path: ".DS_Store"))
        let driver = FakeTailnetNodeDriver()
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "MacBook Pro"),
                stateDirectory: stateDirectory,
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .seconds(60), maxBackoff: .seconds(60))
        )

        await #expect(throws: TailnetSignOutError.logoutFailed(.notStarted)) {
            try await tailnet.signOut(pairings: InMemoryPeerStore())
        }
        let calls = await driver.calls

        #expect(calls == [.stop])
        try FileManager.default.removeItem(at: stateDirectory)
    }
}

private let tailnetClientAddress = "100.64.0.2"
private let offlineLogout = TailnetDriverError.library(code: 7, message: "control is unreachable")

private actor SignOutEnd {
    private var isEnded = false

    func markEnded() {
        isEnded = true
    }

    func hasEnded(within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while !isEnded, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return isEnded
    }
}

private func pairing(_ key: NoisePrivateKey, index: Int) -> PairedPeer {
    PairedPeer(
        id: "client-\(index + 1)",
        name: ["Alex iPhone", "Alex iPad", "Studio Phone"][index],
        publicKey: key.publicKey,
        pairedAtUnixSeconds: 100 + Int64(index)
    )
}

private extension PairedPeer {
    func withNodeID(_ nodeID: TailnetStableNodeID) -> PairedPeer {
        var linked = self
        linked.tailnetNodeID = nodeID
        return linked
    }
}

func makeStateDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: "vetro-sign-out-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    try Data("VTS1 sealed node state".utf8).write(to: directory.appending(path: "vetro-node.state"))
    return directory
}

private func stateFiles(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
}
