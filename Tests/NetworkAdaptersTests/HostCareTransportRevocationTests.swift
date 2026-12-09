import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Host Care Transport Revocation Tests", .serialized, .timeLimit(.minutes(1)))
struct HostCareTransportRevocationTests {
    private final class PairedArbiterFixture: Sendable {
        let hostKey: NoisePrivateKey
        let clientKey: NoisePrivateKey
        let arbiter: HostSessionArbiter
        let negotiated = Mutex<Set<UUID>>([])

        init(hostKey: NoisePrivateKey, clientKey: NoisePrivateKey, arbiter: HostSessionArbiter) {
            self.hostKey = hostKey
            self.clientKey = clientKey
            self.arbiter = arbiter
        }
    }

    @Test("WebSocket transport actor checks care grant right before submit and never transmits revoked frame")
    func webSocketTransportActorChecksCareGrantBeforeSubmit() async throws {
        let fixture = await makePairedArbiter(heartbeat: .disabled)
        let server = HostDualWebSocketServer(arbiter: fixture.arbiter, routeMode: .namedTunnel(accessValidator: nil))
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientDualWebSocketTransport(clientStaticKey: fixture.clientKey, heartbeatPolicy: .disabled)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: fixture.hostKey.publicKey
        )
        defer { Task { await client.close() } }
        let sessionID = try #require(await waitForSessionID(on: fixture.arbiter))
        try await sendHello(on: client)
        try await waitUntil { fixture.negotiated.withLock { $0.contains(sessionID) } }

        let interceptorEntered = Mutex(false)
        let submitGateEntered = Mutex(0)
        await fixture.arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            interceptorEntered.withLock { $0 = true }
            try await proceed()
        }

        let appList = try CareAppList(requestID: UUID(), apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        let listFrame = try WireFrame(channel: .control, payload: ControlMessage.careAppList(appList).encode())
        let auth = ControlSendAuthorization(
            isAuthorized: { true },
            performAuthorizedSubmit: { _ in
                #expect(interceptorEntered.withLock { $0 } == true)
                submitGateEntered.withLock { $0 += 1 }
                return false
            }
        )
        let sent = try await fixture.arbiter.sendFrameIfAuthorized(
            listFrame, forSession: sessionID, authorization: auth
        )
        #expect(interceptorEntered.withLock { $0 } == true)
        #expect(submitGateEntered.withLock { $0 } == 1)
        #expect(sent == false)
        #expect(await fixture.arbiter.activeSessionID == nil)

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
        let fixture = await makePairedArbiter(heartbeat: .default)
        let server = HostQuicServer(arbiter: fixture.arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let first = ClientQuicTransport(clientStaticKey: fixture.clientKey)
        _ = try await first.connect(host: "127.0.0.1", port: port, hostPublicKey: fixture.hostKey.publicKey)
        defer { Task { await first.close() } }
        let firstID = try #require(await waitForSessionID(on: fixture.arbiter))
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await first.sendFrame(WireFrame(channel: .control, payload: hello))
        try await waitUntil { fixture.negotiated.withLock { $0.contains(firstID) } }

        let authorized = Mutex(true)
        let writeEntered = Mutex(false)
        let releaseWrite = Mutex(false)
        await fixture.arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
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
        let auth = ControlSendAuthorization(
            isAuthorized: { authorized.withLock { $0 } },
            performAuthorizedSubmit: { submit in
                guard authorized.withLock({ $0 }) else { return false }
                submit()
                return true
            }
        )
        let sendTask = Task {
            try await fixture.arbiter.sendFrameIfAuthorized(listFrame, forSession: firstID, authorization: auth)
        }
        try await waitUntil { writeEntered.withLock { $0 } }

        await fixture.arbiter.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
            releaseWrite.withLock { $0 = true }
            let sent = try? await sendTask.value
            #expect(sent == false)
            throw .connectionClosed
        }

        let second = ClientQuicTransport(clientStaticKey: fixture.clientKey)
        defer { Task { await second.close() } }
        _ = try? await second.connect(
            host: "127.0.0.1", port: port, hostPublicKey: fixture.hostKey.publicKey, timeoutSeconds: 1.0
        )
        #expect(try await sendTask.value == false)
        #expect(await fixture.arbiter.activeSessionID == nil)
    }

    private func makePairedArbiter(heartbeat: ControlHeartbeatPolicy) async -> PairedArbiterFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: heartbeat
        )
        let fixture = PairedArbiterFixture(hostKey: hostKey, clientKey: clientKey, arbiter: arbiter)
        await arbiter.setFrameHandler { sessionID, action, _ in
            if case .acceptControl(.hello) = action {
                fixture.negotiated.withLock { _ = $0.insert(sessionID) }
            }
        }
        return fixture
    }

    private func sendHello(on client: ClientDualWebSocketTransport) async throws {
        let hello = try ControlMessage.hello(
            protocolVersion: ControlMessage.currentProtocolVersion, deviceName: "iPhone", supportsHEVC: true
        ).encode()
        try await client.sendFrame(WireFrame(channel: .control, payload: hello))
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
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }
}
