import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Host peer revocation", .loopbackNetwork, .timeLimit(.minutes(1)))
struct PeerRevocationTests {
    @Test(
        "An idle control lane delivers the authenticated revoke reason [control:revoke-idle-reason]",
        arguments: [false, true]
    )
    func revokeIdleSession(dualWSS: Bool) async throws {
        let host = NoisePrivateKey()
        let peer = NoisePrivateKey()
        let store = try await makeSinglePeerStore(id: "phone", name: "Phone", publicKey: peer.publicKey)
        let arbiter = HostSessionArbiter(hostStaticKey: host, peerStore: store, controlHeartbeatPolicy: .disabled)
        let frame: WireFrame
        if dualWSS {
            let server = HostDualWebSocketServer(arbiter: arbiter)
            let client = ClientDualWebSocketTransport(clientStaticKey: peer, heartbeatPolicy: .disabled)
            defer {
                Task {
                    await client.close()
                    await server.stop()
                }
            }
            let endpoint = try await DualWebSocketEndpoint(loopbackPort: server.listen(port: 0))
            _ = try await client.connect(endpoint: endpoint, hostPublicKey: host.publicKey)
            _ = try #require(await arbiter.waitForActiveSessionID())
            try await arbiter.revokePeer(publicKey: peer.publicKey)
            frame = try await client.receiveFrame()
        } else {
            let server = HostQuicServer(arbiter: arbiter)
            let client = ClientQuicTransport(clientStaticKey: peer)
            defer {
                Task {
                    await client.close()
                    await server.stop()
                }
            }
            let port = try await server.listen(port: 0)
            _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: host.publicKey)
            _ = try #require(await arbiter.waitForActiveSessionID())
            try await arbiter.revokePeer(publicKey: peer.publicKey)
            frame = try await client.receiveFrame()
        }
        #expect(frame.channel == .control)
        #expect(try ControlMessage.decode(frame.payload) == .revokeSession(reason: .peerRevoked))
        #expect(await arbiter.activeSessionID == nil)
    }

    @Test("Revocation closes both blocked Dual-WSS lanes [control:revoke-blocked-lanes]")
    func revokeClosesBlockedLanes() async throws {
        let host = NoisePrivateKey()
        let peer = NoisePrivateKey()
        let store = try await makeSinglePeerStore(id: "phone", name: "Phone", publicKey: peer.publicKey)
        let arbiter = HostSessionArbiter(hostStaticKey: host, peerStore: store, controlHeartbeatPolicy: .disabled)
        let server = HostDualWebSocketServer(arbiter: arbiter)
        let client = ClientDualWebSocketTransport(clientStaticKey: peer, heartbeatPolicy: .disabled)
        let connected = AsyncSignal()
        let controlBlocked = AsyncSignal()
        let mediaBlocked = AsyncSignal()
        let release = AsyncSignal()
        let controlClosed = Mutex(false)
        let mediaClosed = Mutex(false)
        defer {
            Task {
                await release.signal()
                await client.close()
                await server.stop()
            }
        }
        await arbiter.setSessionEventHandler { event in
            if case .connected = event { await connected.signal() }
        }
        await server.setMediaWriteInterceptor { _, bytes, stream throws(NetworkAdapterError) in
            await stream.setDisconnectHandler { mediaClosed.withLock { $0 = true } }
            await mediaBlocked.signal()
            await release.wait()
            try await stream.sendBinaryMessage(bytes)
        }
        await arbiter.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
            await controlBlocked.signal()
            await release.wait()
            try await submit()
        }
        let endpoint = try await DualWebSocketEndpoint(loopbackPort: server.listen(port: 0))
        _ = try await client.connect(endpoint: endpoint, hostPublicKey: host.publicKey)
        await connected.wait()
        let session = try #require(await arbiter.activeConnection)
        await session.channel.setDisconnectHandler { controlClosed.withLock { $0 = true } }
        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 1).encode())
        let write = Task { try await arbiter.sendFrame(ping) }
        try await arbiter.sendFrame(WireFrame(channel: .bulk, payload: Data([1])))
        await controlBlocked.wait()
        await mediaBlocked.wait()
        #expect(controlClosed.withLock { $0 } == false)
        #expect(mediaClosed.withLock { $0 } == false)

        try await runWithTimeout(seconds: 2) { try await arbiter.revokePeer(publicKey: peer.publicKey) }

        #expect(await arbiter.activeSessionID == nil)
        #expect(controlClosed.withLock { $0 })
        #expect(mediaClosed.withLock { $0 })
        await release.signal()
        await #expect(throws: NetworkAdapterError.connectionClosed) { try await write.value }
    }

    @Test(
        "A failed delete leaves the marked peer offline and unauthorized [control:revoke-delete-failure]",
        arguments: [false, true]
    )
    func failedDeleteKeepsPeerUnauthorized(replayMarks: Bool) async throws {
        let host = NoisePrivateKey()
        let keys = [NoisePrivateKey(), NoisePrivateKey()].sorted { $0.publicKey.hexString < $1.publicKey.hexString }
        let peer = try #require(keys.last)
        let expectedMarks = replayMarks ? keys.map(\.publicKey) : [peer.publicKey]
        let record = PairedPeer(id: "phone", name: "Phone", publicKey: peer.publicKey, pairedAtUnixSeconds: 1)
        let store = StoppablePeerStore(backing: DurableTestPeerBacking(initialPeers: [record]))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("marks.json")
        let marks = FileRevokeMarkStore(fileURL: url)
        let server = HostQuicServer(hostStaticKey: host, peerStore: store, revokeMarkStore: marks)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: peer)
        let reconnect = ClientQuicTransport(clientStaticKey: peer)
        defer {
            Task {
                await client.close()
                await reconnect.close()
                await server.stop()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: host.publicKey)
        #expect(await server.activePeerPublicKey == peer.publicKey)
        await store.setTrap(.stopBeforeRevokeDelete)
        let revoke = Task {
            if replayMarks {
                for key in expectedMarks { try await marks.saveMark(for: key) }
                try await server.arbiter.applyPendingRevokeMarks()
            } else {
                try await server.revokePeer(publicKey: peer.publicKey)
            }
        }
        await store.waitUntilTrapEntered()
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await FileRevokeMarkStore(fileURL: url).loadMarks() == expectedMarks)
        await store.armNextTrapAndRelease(.failRevokeDelete)
        await #expect(throws: NetworkAdapterError.peerPersistenceFailed("delete peer")) { try await revoke.value }
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await store.loadPeers() == [record])
        #expect(try await FileRevokeMarkStore(fileURL: url).loadMarks() == expectedMarks)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await reconnect.connect(host: "127.0.0.1", port: port, hostPublicKey: host.publicKey)
        }
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await reconnect.probe(host: "127.0.0.1", port: port, hostPublicKey: host.publicKey)
        }
        await server.stop()
        let restarted = HostQuicServer(
            hostStaticKey: host,
            peerStore: store,
            revokeMarkStore: FileRevokeMarkStore(fileURL: url)
        )
        let newPort = try await restarted.listen(port: 0)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await reconnect.connect(host: "127.0.0.1", port: newPort, hostPublicKey: host.publicKey)
        }
        await restarted.stop()
        #expect(try await store.loadPeers().isEmpty)
        #expect(try await FileRevokeMarkStore(fileURL: url).loadMarks().isEmpty)
    }

    @Test("A failed mark write blocks the peer until revocation succeeds [control:revoke-mark-failure]")
    func failedMarkWriteLeavesPeerBlockedUntilRetry() async throws {
        let host = NoisePrivateKey()
        let peer = NoisePrivateKey()
        let store = try await makeSinglePeerStore(id: "phone", name: "Phone", publicKey: peer.publicKey)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marks = StoppableRevokeMarkStore(fileURL: folder.appendingPathComponent("marks.json"))
        let server = HostQuicServer(hostStaticKey: host, peerStore: store, revokeMarkStore: marks)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: peer)
        defer {
            Task {
                await client.close()
                await server.stop()
            }
        }
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: host.publicKey)
        #expect(await server.activePeerPublicKey == peer.publicKey)
        let error = NetworkAdapterError.peerPersistenceFailed("save mark")
        await marks.setSaveMarkError(error)
        await #expect(throws: error) { try await server.revokePeer(publicKey: peer.publicKey) }
        #expect(await server.activePeerPublicKey == nil)
        #expect(try await store.containsPeer(publicKey: peer.publicKey))
        #expect(try await marks.loadMarks().isEmpty)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: host.publicKey)
        }

        await marks.setSaveMarkError(nil)
        try await server.revokePeer(publicKey: peer.publicKey)
        #expect(try await store.loadPeers().isEmpty)
        let ticket = await server.beginPairing(mode: .qrCode)
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: host.publicKey,
            preSharedKey: ticket.preSharedKey
        )
        #expect(await server.activePeerPublicKey == peer.publicKey)
    }

    @Test("A mark after startup blocks a new Pairing for that key [control:revoke-mark-pairing]")
    func markBlocksPairingBeforeReplay() async throws {
        let host = NoisePrivateKey()
        let peer = NoisePrivateKey()
        let store = InMemoryPeerStore()
        let marks = InMemoryRevokeMarkStore()
        let server = HostQuicServer(hostStaticKey: host, peerStore: store, revokeMarkStore: marks)
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: peer)
        defer {
            Task {
                await client.close()
                await server.stop()
            }
        }
        let ticket = await server.beginPairing(mode: .qrCode)
        try await marks.saveMark(for: peer.publicKey)
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: host.publicKey,
                preSharedKey: ticket.preSharedKey
            )
        }
        #expect(try await store.loadPeers().isEmpty)
        #expect(try await marks.loadMarks() == [peer.publicKey])
    }

    @Test("Revocation cancels the media bind and rolls back Pairing [control:revoke-cancel-bind]")
    func revokeCancelsPendingBind() async throws {
        let host = NoisePrivateKey()
        let peer = NoisePrivateKey()
        let store = InMemoryPeerStore()
        let arbiter = HostSessionArbiter(hostStaticKey: host, peerStore: store)
        let server = HostDualWebSocketServer(arbiter: arbiter)
        let client = ClientDualWebSocketTransport(clientStaticKey: peer)
        let beforeBind = AsyncSignal()
        let release = AsyncSignal()
        defer {
            Task {
                await release.signal()
                await client.close()
                await server.stop()
            }
        }
        let endpoint = try await DualWebSocketEndpoint(loopbackPort: server.listen(port: 0))
        let ticket = await arbiter.beginPairing(mode: .qrCode)
        await client.setBeforeMediaOpenHookForTesting {
            await beforeBind.signal()
            await release.wait()
        }
        let pairing = Task {
            try await client.pair(
                endpoint: endpoint,
                hostPublicKey: host.publicKey,
                ticketID: ticket.ticketID,
                preSharedKey: ticket.preSharedKey
            )
        }
        await beforeBind.wait()
        #expect(await server.pendingMediaBinds.count == 1)
        #expect(try await store.containsPeer(publicKey: peer.publicKey))

        try await runWithTimeout(seconds: 2) { try await arbiter.revokePeer(publicKey: peer.publicKey) }

        #expect(await server.pendingMediaBinds.isEmpty)
        #expect(await server.activeMediaChannels.isEmpty)
        #expect(try await store.loadPeers().isEmpty)
        await release.signal()
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) { _ = try await pairing.value }
        #expect(await arbiter.activeSessionID == nil)
    }
}

extension PeerRevocationTests {
    private enum Grouping: CaseIterable {
        case left, right, leftIdentity, rightIdentity
    }

    private typealias Step<Input, Output> = (Input) async throws(NetworkAdapterError) -> Output

    private func then<Input, Middle, Output>(
        _ first: @escaping Step<Input, Middle>,
        _ second: @escaping Step<Middle, Output>
    ) -> Step<Input, Output> {
        { input async throws(NetworkAdapterError) in
            try await second(first(input))
        }
    }

    @Test(
        "Revocation and replay keep the first error and mark order [control:revoke-store-order]",
        arguments: [false, true]
    )
    func revokeStoreOrder(failDelete: Bool) async throws {
        let key = NoisePrivateKey().publicKey
        let other = NoisePrivateKey().publicKey
        let record = PairedPeer(id: "phone", name: "Phone", publicKey: key, pairedAtUnixSeconds: 1)
        let keepKey: Step<NoisePublicKey, NoisePublicKey> = { $0 }
        let keepMarks: Step<[NoisePublicKey], [NoisePublicKey]> = { $0 }
        for grouping in Grouping.allCases {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("marks.json")
            let disk = FileRevokeMarkStore(fileURL: url)
            try await disk.saveMark(for: other)
            let marks = StoppableRevokeMarkStore(fileURL: url)
            let peers = StoppablePeerStore(backing: DurableTestPeerBacking(initialPeers: [record]))
            let host = HostSessionArbiter(hostStaticKey: NoisePrivateKey(), peerStore: peers, revokeMarkStore: marks)
            if failDelete {
                await peers.setTrap(.failRevokeDelete)
                await marks.setClearMarkError(.peerPersistenceFailed("clear mark"))
            }
            let revoke: Step<NoisePublicKey, Void> = { key async throws(NetworkAdapterError) in
                try await host.revokePeer(publicKey: key)
            }
            let replay: Step<Void, Void> = { _ async throws(NetworkAdapterError) in
                try await host.applyPendingRevokeMarks()
            }
            let read: Step<Void, [NoisePublicKey]> = { _ async throws(NetworkAdapterError) in
                try await marks.loadMarks()
            }
            let left = then(then(revoke, replay), read)
            let run = switch grouping {
            case .left: left
            case .right: then(revoke, then(replay, read))
            case .leftIdentity: then(keepKey, left)
            case .rightIdentity: then(left, keepMarks)
            }
            if failDelete {
                await #expect(throws: NetworkAdapterError.peerPersistenceFailed("delete peer")) {
                    _ = try await run(key)
                }
                #expect(await marks.operations == [.save(key)])
                #expect(try await peers.loadPeers() == [record])
                #expect(try await disk.loadMarks() == [key, other].sorted { $0.hexString < $1.hexString })
            } else {
                #expect(try await run(key).isEmpty)
                #expect(await marks.operations == [.save(key), .clear(key), .load, .clear(other), .load])
                #expect(try await peers.loadPeers().isEmpty)
            }
        }
    }
}
