import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Short Authenticated Noise Power Action Hardening")
struct ShortNoisePowerActionHardeningTests {
    @Test("QUIC sendPowerAction on connected transport keeps active Session open")
    func quicSendPowerActionKeepsConnectedSessionOpen() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
        await arbiter.setPowerActionHandler { request in
            PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        defer { Task { await client.close() } }
        _ = try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
        let originalSessionID = try #require(await arbiter.activeSessionID)

        let lockID = UUID()
        let result = try await client.sendPowerAction(
            .lock,
            requestID: lockID,
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey
        )
        #expect(result == PowerActionResult(requestID: lockID, action: .lock, status: .done))
        #expect(await client.isConnected)
        #expect(await arbiter.activeSessionID == originalSessionID)
        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 42).encode())
        try await client.sendFrame(pingFrame)
    }

    @Test("Lost reply after submission stops fallback on QUIC and Dual-WSS")
    func lostReplyAfterSubmissionStopsFallback() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeDelayedArbiter(hostKey: hostKey, clientKey: clientKey)
        let hostHandlerCalls = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            hostHandlerCalls.withLock { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(400))
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let attempted = Mutex<[String]>([])
        let client = ShortPowerActionClient(
            hostAddressResolver: { _ in ["127.0.0.1", "127.0.0.1"] },
            sendQUIC: { request, host, port throws(NetworkAdapterError) in
                attempted.withLock { $0.append("quic:\(host)") }
                let transport = ClientQuicTransport(clientStaticKey: clientKey)
                return try await transport.sendPowerAction(
                    request.action,
                    requestID: request.requestID,
                    host: host,
                    port: port,
                    hostPublicKey: request.hostPublicKey,
                    timeoutSeconds: request.timeoutSeconds,
                    canSendPowerFrame: request.canSendPowerFrame
                )
            },
            sendDualWSS: { _, route, _ throws(NetworkAdapterError) in
                attempted.withLock { $0.append("wss:\(route.canonicalString)") }
                throw .connectionClosed
            }
        )
        let outcome = await client.sendPowerAction(
            .sleep,
            routes: [
                .localNetwork(host: "mac.local", port: quicPort),
                .cloudflareNamedTunnel(hostname: "mac.example.com")
            ],
            hostPublicKey: hostKey.publicKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.12
        )
        #expect(outcome == .replyUncertain)
        #expect(attempted.withLock { $0 } == ["quic:127.0.0.1"])
        #expect(hostHandlerCalls.withLock { $0 } == 1)
        try await assertDualWSSLostReplyIsUncertain(
            arbiter: arbiter,
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey
        )
    }

    @Test("Pre-transmit power frame gate aborts QUIC and Dual-WSS with 0 Host calls")
    func preTransmitGateAbortsBeforeFrameSubmission() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeDelayedArbiter(hostKey: hostKey, clientKey: clientKey)
        let hostCalls = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            hostCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)

        let quicChecks = Mutex(0)
        let quicClient = ClientQuicTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.powerActionCancelledByCaller) {
            _ = try await quicClient.sendPowerAction(
                .lock,
                host: "127.0.0.1",
                port: quicPort,
                hostPublicKey: hostKey.publicKey,
                canSendPowerFrame: {
                    quicChecks.withLock { $0 += 1
                        return $0
                    } == 1
                }
            )
        }
        #expect(quicChecks.withLock { $0 } == 2)

        let wssChecks = Mutex(0)
        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        await #expect(throws: NetworkAdapterError.powerActionCancelledByCaller) {
            _ = try await wssClient.sendPowerAction(
                .sleep,
                endpoint: wssEndpoint,
                hostPublicKey: hostKey.publicKey,
                canSendPowerFrame: {
                    wssChecks.withLock { $0 += 1
                        return $0
                    } == 1
                }
            )
        }
        #expect(wssChecks.withLock { $0 } == 2)
        #expect(hostCalls.withLock { $0 } == 0)
    }

    private func makeDelayedArbiter(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey
    ) -> HostSessionArbiter {
        let store = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        return HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: store,
            controlHeartbeatPolicy: .disabled
        )
    }

    private func assertDualWSSLostReplyIsUncertain(
        arbiter: HostSessionArbiter,
        clientKey: NoisePrivateKey,
        hostPublicKey: NoisePublicKey
    ) async throws {
        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
        let wssClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        do {
            _ = try await wssClient.sendPowerAction(
                .sleep,
                endpoint: wssEndpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: 0.12
            )
            Issue.record("Expected powerActionReplyUncertain on lost Dual-WSS reply")
        } catch {
            guard case .powerActionReplyUncertain = error else {
                Issue.record("Expected powerActionReplyUncertain, got \(error)")
                return
            }
        }
    }
}
