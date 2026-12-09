import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Host Care Transport Revocation Tests", .serialized, .timeLimit(.minutes(1)))
struct HostCareTransportRevocationTests {
    @Test("WebSocket transport actor checks care grant right before submit and never transmits revoked frame")
    func webSocketTransportActorChecksCareGrantBeforeSubmit() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(
                id: "iphone",
                name: "iPhone",
                publicKey: clientKey.publicKey,
                pairedAtUnixSeconds: 1000
            )
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: .disabled
        )
        let negotiated = Mutex<Set<UUID>>([])
        await arbiter.setFrameHandler { sessionID, action, _ in
            if case .acceptControl(.hello) = action {
                negotiated.withLock { _ = $0.insert(sessionID) }
            }
        }
        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: .disabled)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        defer { Task { await client.close() } }
        let sessionID = try #require(await waitForSessionID(on: arbiter))
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: hello))
        try await waitUntil { negotiated.withLock { $0.contains(sessionID) } }

        let authorized = Mutex(true)
        let interceptorEntered = Mutex(false)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            #expect(authorized.withLock { $0 } == true)
            interceptorEntered.withLock { $0 = true }
            authorized.withLock { $0 = false }
            try await proceed()
        }

        let appList = try CareAppList(requestID: UUID(), apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        let listFrame = try WireFrame(channel: .control, payload: ControlMessage.careAppList(appList).encode())
        let sent = try await arbiter.sendFrameIfAuthorized(listFrame, forSession: sessionID) {
            authorized.withLock { $0 }
        }
        #expect(interceptorEntered.withLock { $0 } == true)
        #expect(sent == false)
        #expect(await arbiter.activeSessionID == nil)

        var receivedRevokedFrame = false
        if let frame = try? await client.receiveFrame(),
           let message = try? ControlMessage.decode(frame.payload),
           case .careAppList = message {
            receivedRevokedFrame = true
        }
        #expect(!receivedRevokedFrame)
    }

    @Test("Post-encrypt revocation while Session is displaced prevents reconnect rollback from restoring it")
    func displacedSessionRevokedAfterEncryptIsNotRestoredOnReconnectFailure() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(hostStaticKey: hostKey, peerStore: store, defaultInputEnabled: true)
        let negotiated = Mutex<Set<UUID>>([])
        await arbiter.setFrameHandler { sessionID, action, _ in
            if case .acceptControl(.hello) = action { negotiated.withLock { _ = $0.insert(sessionID) } }
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let first = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await waitForSessionID(on: arbiter))
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await waitUntil { negotiated.withLock { $0.contains(firstID) } }

        let authorized = Mutex(true)
        let writeEntered = Mutex(false)
        let releaseWrite = Mutex(false)
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            writeEntered.withLock { $0 = true }
            let deadline = ContinuousClock.now + .seconds(3)
            while !releaseWrite.withLock({ $0 }), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(5))
            }
            authorized.withLock { $0 = false }
            try await proceed()
        }

        let appList = try CareAppList(requestID: UUID(), apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        let listFrame = try WireFrame(channel: .control, payload: ControlMessage.careAppList(appList).encode())
        let sendTask = Task {
            try await arbiter.sendFrameIfAuthorized(listFrame, forSession: firstID) { authorized.withLock { $0 } }
        }
        try await waitUntil { writeEntered.withLock { $0 } }

        await arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            releaseWrite.withLock { $0 = true }
            let sent = try? await sendTask.value
            #expect(sent == false)
            throw .connectionClosed
        }

        let second = ClientQuicTransport(clientStaticKey: clientKey)
        defer { Task { await second.close() } }
        _ = try? await second.connect(
            host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey, timeoutSeconds: 1.0
        )
        #expect(try await sendTask.value == false)
        #expect(await arbiter.activeSessionID == nil)
    }

    private func waitForSessionID(on arbiter: HostSessionArbiter) async -> UUID? {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if let sessionID = await arbiter.activeSessionID {
                return sessionID
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    private func waitUntil(_ condition: @escaping @Sendable () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }
}
