import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

enum RevokeStopPoint: String, CaseIterable, Sendable {
    case afterMarkSaveBeforeHeldPeerSave
    case afterStalePeerSaveBeforeRollback
    case afterRollbackDeleteBeforeMarkClear
    case afterMarkSaveBeforeDirectRevokeDelete
    case afterDirectRevokeDeleteBeforeMarkClear
}

private struct SimulatedStopFixture {
    let hostKey: NoisePrivateKey
    let revokedKey: NoisePrivateKey
    let oldPort: UInt16
    let oldServer: HostQuicServer
    let oldPeerStore: StoppablePeerStore
    let oldMarkStore: StoppableRevokeMarkStore
    let backing: DurableTestPeerBacking
    let markURL: URL
}

@Suite("Pairing and Revoke Race Regression Suite", .loopbackNetwork, .timeLimit(.minutes(1)))
struct PairingRevokeRaceTests {
    @Test(
        "Revoke waits for a held pairing save and its rollback before returning [control:revoke-waits-for-pairing-save]"
    )
    func revokeWaitsForHeldPairingSaveAndLeavesZeroWritesAfterReturn() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let markURL = makeTemporaryMarkURL()
        defer { try? FileManager.default.removeItem(at: markURL.deletingLastPathComponent()) }

        let peerStore = GatedPeerStore()
        await peerStore.armGate(on: .savePeer)
        let markStore = FileRevokeMarkStore(fileURL: markURL)
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore, revokeMarkStore: markStore)
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .qrCode)
        let client = ClientQuicTransport(clientStaticKey: clientKey)

        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "iPhone"
            )
        }

        let revokeWaitEntered = AsyncSignal()
        let revokeReturned = Mutex(false)
        await server.arbiter.setRevokeWaitObserverForTesting { key in
            if key == clientKey.publicKey {
                await revokeWaitEntered.signal()
            }
        }

        await peerStore.waitUntilGateEntered()
        let revokeTask = Task {
            try await server.revokePeer(publicKey: clientKey.publicKey)
            revokeReturned.withLock { $0 = true }
        }

        await revokeWaitEntered.wait()
        #expect(revokeReturned.withLock { $0 } == false)
        #expect(try await FileRevokeMarkStore(fileURL: markURL).loadMarks() == [clientKey.publicKey])

        await peerStore.releaseGate()
        try await revokeTask.value
        await server.arbiter.setRevokeWaitObserverForTesting(nil)

        let writesAtRevokeReturn = await peerStore.saveWriteCount(for: clientKey.publicKey)
        let peersAtRevokeReturn = try await peerStore.loadPeers()
        let marksAtRevokeReturn = try await FileRevokeMarkStore(fileURL: markURL).loadMarks()

        await peerStore.waitUntilGatedSaveEnds()
        let pairOutcome = await pairTask.result

        let writesAfterPairingEnds = await peerStore.saveWriteCount(for: clientKey.publicKey)
        let peersAfterPairingEnds = try await peerStore.loadPeers()

        #expect(writesAfterPairingEnds == writesAtRevokeReturn)
        #expect(peersAtRevokeReturn.isEmpty)
        #expect(peersAfterPairingEnds.isEmpty)
        #expect(marksAtRevokeReturn.isEmpty)
        if case .success = pairOutcome {
            Issue.record("Ended pairing must fail for the client after revoke")
        }

        let reconnectClient = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await reconnectClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }

        await reconnectClient.close()
        await client.close()
        await server.stop()
    }

    @Test(
        "A Host restart after a stop at each revoke or save write leaves zero records of the revoked Client",
        arguments: RevokeStopPoint.allCases
    )
    func hostRestartAfterStopAtEachWritePointLeavesZeroRevokedRecords(stopPoint: RevokeStopPoint) async throws {
        let hostKey = NoisePrivateKey()
        let revokedKey = NoisePrivateKey()
        let keptKey = NoisePrivateKey()
        let keptPeer = PairedPeer(
            id: "kept-1",
            name: "Kept iPad",
            publicKey: keptKey.publicKey,
            pairedAtUnixSeconds: 50
        )
        let markURL = makeTemporaryMarkURL()
        defer { try? FileManager.default.removeItem(at: markURL.deletingLastPathComponent()) }

        let backing = DurableTestPeerBacking(
            initialPeers: initialPeers(for: stopPoint, keptPeer: keptPeer, revokedKey: revokedKey.publicKey)
        )
        let oldPeerStore = StoppablePeerStore(backing: backing)
        let oldMarkStore = StoppableRevokeMarkStore(fileURL: markURL)
        let oldServer = HostQuicServer(hostStaticKey: hostKey, peerStore: oldPeerStore, revokeMarkStore: oldMarkStore)
        let oldPort = try await oldServer.listen(port: 0)

        let fixture = SimulatedStopFixture(
            hostKey: hostKey,
            revokedKey: revokedKey,
            oldPort: oldPort,
            oldServer: oldServer,
            oldPeerStore: oldPeerStore,
            oldMarkStore: oldMarkStore,
            backing: backing,
            markURL: markURL
        )
        try await runUntilSimulatedStop(stopPoint: stopPoint, fixture: fixture)

        #expect(try await FileRevokeMarkStore(fileURL: markURL).loadMarks() == [revokedKey.publicKey])

        let restartedPeerStore = StoppablePeerStore(backing: backing)
        let restartedServer = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: restartedPeerStore,
            revokeMarkStore: FileRevokeMarkStore(fileURL: markURL)
        )
        let restartedPort = try await restartedServer.listen(port: 0)

        #expect(try await restartedPeerStore.loadPeers() == [keptPeer])
        #expect(await backing.containsPeer(publicKey: revokedKey.publicKey) == false)
        #expect(try await FileRevokeMarkStore(fileURL: markURL).loadMarks().isEmpty)

        let reconnectClient = ClientQuicTransport(clientStaticKey: revokedKey)
        await #expect(throws: NetworkAdapterError.self) {
            _ = try await reconnectClient.connect(
                host: "127.0.0.1",
                port: restartedPort,
                hostPublicKey: hostKey.publicKey
            )
        }

        await reconnectClient.close()
        await restartedServer.stop()
    }

    @Test("Revoke disconnects the active session and frees the slot even when mark cleanup fails")
    func revokeDisconnectsActiveSessionAndFreesSlotWhenMarkClearFails() async throws {
        let hostKey = NoisePrivateKey()
        let revokedKey = NoisePrivateKey()
        let otherKey = NoisePrivateKey()
        let markURL = makeTemporaryMarkURL()
        defer { try? FileManager.default.removeItem(at: markURL.deletingLastPathComponent()) }

        let backing = DurableTestPeerBacking(initialPeers: [
            PairedPeer(id: "rev-1", name: "Revoked iPhone", publicKey: revokedKey.publicKey, pairedAtUnixSeconds: 10),
            PairedPeer(id: "other-1", name: "Other iPad", publicKey: otherKey.publicKey, pairedAtUnixSeconds: 20)
        ])
        let peerStore = StoppablePeerStore(backing: backing)
        let markStore = StoppableRevokeMarkStore(fileURL: markURL)
        await markStore.setClearMarkError(.connectionClosed)
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore, revokeMarkStore: markStore)
        let port = try await server.listen(port: 0)

        let revokedClient = ClientQuicTransport(clientStaticKey: revokedKey)
        _ = try await revokedClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(await server.arbiter.activePeerPublicKey == revokedKey.publicKey)

        await #expect(throws: NetworkAdapterError.connectionClosed) {
            try await server.revokePeer(publicKey: revokedKey.publicKey)
        }

        #expect(await server.arbiter.activePeerPublicKey == nil)
        #expect(try await peerStore.containsPeer(publicKey: revokedKey.publicKey) == false)
        #expect(try await FileRevokeMarkStore(fileURL: markURL).loadMarks() == [revokedKey.publicKey])

        let otherClient = ClientQuicTransport(clientStaticKey: otherKey)
        _ = try await otherClient.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        #expect(await server.arbiter.activePeerPublicKey == otherKey.publicKey)

        await otherClient.close()
        await revokedClient.close()
        await server.stop()
    }

    @Test("Stop while listen applies pending revoke marks rejects QUIC and Dual-WSS startup")
    func stopDuringListenApplyPendingRevokeMarksRejectsStartup() async {
        let hostKey = NoisePrivateKey()
        let markURL = makeTemporaryMarkURL()
        defer { try? FileManager.default.removeItem(at: markURL.deletingLastPathComponent()) }

        let quicMarks = StoppableRevokeMarkStore(fileURL: markURL)
        await quicMarks.armTrapOnLoadMarks()
        let quicServer = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            revokeMarkStore: quicMarks
        )
        let quicListen = Task { try await quicServer.listen(port: 0) }
        await quicMarks.waitUntilLoadMarksTrapped()
        await quicServer.stop()
        await quicMarks.releaseLoadMarksTrap()
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await quicListen.value
        }
        #expect(await quicServer.boundPort == nil)

        let wsMarks = StoppableRevokeMarkStore(fileURL: markURL)
        await wsMarks.armTrapOnLoadMarks()
        let wsServer = HostDualWebSocketServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            revokeMarkStore: wsMarks
        )
        let wsListen = Task { try await wsServer.listen(port: 0) }
        await wsMarks.waitUntilLoadMarksTrapped()
        await wsServer.stop()
        await wsMarks.releaseLoadMarksTrap()
        await #expect(throws: NetworkAdapterError.connectionClosed) {
            _ = try await wsListen.value
        }
        #expect(await wsServer.boundPort == nil)
    }

    @Test("Replaying pending revoke marks on an active arbiter disconnects the revoked session and frees the slot")
    func replayingPendingRevokeMarksDisconnectsLiveSessionAndFreesSlot() async throws {
        let hostKey = NoisePrivateKey()
        let revokedKey = NoisePrivateKey()
        let otherKey = NoisePrivateKey()
        let markURL = makeTemporaryMarkURL()
        defer { try? FileManager.default.removeItem(at: markURL.deletingLastPathComponent()) }

        let backing = DurableTestPeerBacking(initialPeers: [
            PairedPeer(id: "rev-1", name: "Revoked iPhone", publicKey: revokedKey.publicKey, pairedAtUnixSeconds: 10),
            PairedPeer(id: "other-1", name: "Other iPad", publicKey: otherKey.publicKey, pairedAtUnixSeconds: 20)
        ])
        let peerStore = StoppablePeerStore(backing: backing)
        let markStore = FileRevokeMarkStore(fileURL: markURL)
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: peerStore, revokeMarkStore: markStore)
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)

        let revokedClient = ClientQuicTransport(clientStaticKey: revokedKey)
        _ = try await revokedClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        #expect(await arbiter.activePeerPublicKey == revokedKey.publicKey)

        try await markStore.saveMark(for: revokedKey.publicKey)

        let wsServer = HostDualWebSocketServer(arbiter: arbiter)
        _ = try await wsServer.listen(port: 0)

        #expect(await arbiter.activePeerPublicKey == nil)
        #expect(try await peerStore.containsPeer(publicKey: revokedKey.publicKey) == false)
        #expect(try await markStore.loadMarks().isEmpty)

        let otherClient = ClientQuicTransport(clientStaticKey: otherKey)
        _ = try await otherClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        #expect(await arbiter.activePeerPublicKey == otherKey.publicKey)

        await otherClient.close()
        await revokedClient.close()
        await wsServer.stop()
        await quicServer.stop()
    }
}

private extension PairingRevokeRaceTests {
    func initialPeers(
        for stopPoint: RevokeStopPoint,
        keptPeer: PairedPeer,
        revokedKey: NoisePublicKey
    ) -> [PairedPeer] {
        switch stopPoint {
        case .afterMarkSaveBeforeHeldPeerSave, .afterStalePeerSaveBeforeRollback, .afterRollbackDeleteBeforeMarkClear:
            [keptPeer]
        case .afterMarkSaveBeforeDirectRevokeDelete, .afterDirectRevokeDeleteBeforeMarkClear:
            [
                keptPeer,
                PairedPeer(id: "rev-1", name: "Revoked iPhone", publicKey: revokedKey, pairedAtUnixSeconds: 99)
            ]
        }
    }

    func runUntilSimulatedStop(stopPoint: RevokeStopPoint, fixture: SimulatedStopFixture) async throws {
        switch stopPoint {
        case .afterMarkSaveBeforeHeldPeerSave:
            try await stopAfterMarkSaveBeforeHeldPeerSave(fixture)
        case .afterStalePeerSaveBeforeRollback:
            try await stopDuringHeldSaveRevoke(
                fixture,
                nextTrap: .stopAfterSavePeerWrite,
                expectStaleRecordPresent: true
            )
        case .afterRollbackDeleteBeforeMarkClear:
            try await stopDuringHeldSaveRevoke(
                fixture,
                nextTrap: .stopAfterRevokeDelete,
                expectStaleRecordPresent: false
            )
        case .afterMarkSaveBeforeDirectRevokeDelete:
            try await stopDuringDirectRevoke(
                fixture,
                trap: .stopBeforeRevokeDelete,
                expectRecordPresent: true
            )
        case .afterDirectRevokeDeleteBeforeMarkClear:
            try await stopDuringDirectRevoke(
                fixture,
                trap: .stopAfterRevokeDelete,
                expectRecordPresent: false
            )
        }
    }

    func stopAfterMarkSaveBeforeHeldPeerSave(_ fixture: SimulatedStopFixture) async throws {
        await fixture.oldPeerStore.setTrap(.holdBeforeSavePeer)
        await fixture.oldMarkStore.armTrapAfterSaveMark()
        let (client, pairTask) = await startHeldPairing(fixture)
        await fixture.oldPeerStore.waitUntilTrapEntered()

        let revokeTask = Task { try await fixture.oldServer.revokePeer(publicKey: fixture.revokedKey.publicKey) }
        await fixture.oldMarkStore.waitUntilSaveMarkTrapped()
        await stopOldHost(fixture, revokeTask: revokeTask)
        _ = await pairTask.result
        await client.close()
    }

    func stopDuringHeldSaveRevoke(
        _ fixture: SimulatedStopFixture,
        nextTrap: StoppablePeerStore.Trap,
        expectStaleRecordPresent: Bool
    ) async throws {
        await fixture.oldPeerStore.setTrap(.holdBeforeSavePeer)
        let (client, pairTask) = await startHeldPairing(fixture)
        let revokeWaitEntered = AsyncSignal()
        await fixture.oldServer.arbiter.setRevokeWaitObserverForTesting { key in
            if key == fixture.revokedKey.publicKey {
                await revokeWaitEntered.signal()
            }
        }
        await fixture.oldPeerStore.waitUntilTrapEntered()

        let revokeTask = Task { try await fixture.oldServer.revokePeer(publicKey: fixture.revokedKey.publicKey) }
        await revokeWaitEntered.wait()
        await fixture.oldPeerStore.armNextTrapAndRelease(nextTrap)
        await fixture.oldPeerStore.waitUntilTrapEntered()
        #expect(await fixture.backing.containsPeer(publicKey: fixture.revokedKey.publicKey) == expectStaleRecordPresent)

        await stopOldHost(fixture, revokeTask: revokeTask)
        _ = await pairTask.result
        await client.close()
    }

    func stopDuringDirectRevoke(
        _ fixture: SimulatedStopFixture,
        trap: StoppablePeerStore.Trap,
        expectRecordPresent: Bool
    ) async throws {
        await fixture.oldPeerStore.setTrap(trap)
        let revokeTask = Task { try await fixture.oldServer.revokePeer(publicKey: fixture.revokedKey.publicKey) }
        await fixture.oldPeerStore.waitUntilTrapEntered()
        #expect(await fixture.backing.containsPeer(publicKey: fixture.revokedKey.publicKey) == expectRecordPresent)
        #expect(try await FileRevokeMarkStore(fileURL: fixture.markURL).loadMarks() == [fixture.revokedKey.publicKey])
        await stopOldHost(fixture, revokeTask: revokeTask)
    }

    func startHeldPairing(
        _ fixture: SimulatedStopFixture
    ) async -> (ClientQuicTransport, Task<String, any Error>) {
        let ticket = await fixture.oldServer.beginPairing(mode: .qrCode)
        let client = ClientQuicTransport(clientStaticKey: fixture.revokedKey)
        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: fixture.oldPort,
                hostPublicKey: fixture.hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "Revoked iPhone"
            )
        }
        return (client, pairTask)
    }

    func stopOldHost(
        _ fixture: SimulatedStopFixture,
        revokeTask: Task<Void, any Error>
    ) async {
        await fixture.oldMarkStore.simulateHostStop()
        await fixture.oldPeerStore.simulateHostStop()
        revokeTask.cancel()
        await fixture.oldServer.stop()
        _ = await revokeTask.result
    }

    func makeTemporaryMarkURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-revoke-marks-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("marks.json")
    }
}
