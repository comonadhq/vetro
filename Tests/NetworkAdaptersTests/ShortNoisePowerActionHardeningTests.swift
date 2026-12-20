import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Short Authenticated Noise Power Action Hardening", .loopbackNetwork, .timeLimit(.minutes(1)))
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
        let quicReplyHold = PowerReplyHoldLatch()
        defer { quicReplyHold.release() }
        let quicServer = HostQuicServer(arbiter: arbiter)
        await arbiter.setPowerActionHandler { request in
            hostHandlerCalls.withLock { $0 += 1 }
            await quicReplyHold.waitUntilReleased()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }

        let recorder = FallbackAttemptRecorder()
        let client = makePowerActionFallbackClient(clientKey: clientKey, recorder: recorder)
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
        quicReplyHold.release()
        #expect(outcome == .replyUncertain)
        #expect(recorder.errorDetail?.contains("requestTimedOut") == true)
        #expect(recorder.attempted == ["quic:127.0.0.1"])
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

    private func makePowerActionFallbackClient(
        clientKey: NoisePrivateKey,
        recorder: FallbackAttemptRecorder
    ) -> ShortPowerActionClient {
        ShortPowerActionClient(
            hostAddressResolver: { _ in ["127.0.0.1", "127.0.0.1"] },
            sendQUIC: { request, host, port throws(NetworkAdapterError) in
                recorder.recordAttempt("quic:\(host)")
                let transport = ClientQuicTransport(clientStaticKey: clientKey)
                do throws(NetworkAdapterError) {
                    return try await transport.sendPowerAction(
                        request.action,
                        requestID: request.requestID,
                        host: host,
                        port: port,
                        hostPublicKey: request.hostPublicKey,
                        timeoutSeconds: request.timeoutSeconds,
                        canSendPowerFrame: request.canSendPowerFrame
                    )
                } catch {
                    if case let .powerActionReplyUncertain(detail) = error {
                        recorder.recordErrorDetail(detail)
                    }
                    throw error
                }
            },
            sendDualWSS: { _, route, _ throws(NetworkAdapterError) in
                recorder.recordAttempt("wss:\(route.canonicalString)")
                throw .connectionClosed
            }
        )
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
        let wssHandlerCalls = Mutex(0)
        let wssReplyHold = PowerReplyHoldLatch()
        defer { wssReplyHold.release() }
        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        await arbiter.setPowerActionHandler { request in
            wssHandlerCalls.withLock { $0 += 1 }
            await wssReplyHold.waitUntilReleased()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let wssEndpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)
        let recorder = FallbackAttemptRecorder()
        let client = ShortPowerActionClient(
            hostAddressResolver: { _ in ["127.0.0.1"] },
            sendQUIC: { _, host, _ throws(NetworkAdapterError) in
                recorder.recordAttempt("quic:\(host)")
                throw .connectionClosed
            },
            sendDualWSS: { request, route, _ throws(NetworkAdapterError) in
                recorder.recordAttempt("wss:\(route.canonicalString)")
                let transport = ClientDualWebSocketTransport(clientStaticKey: clientKey)
                do throws(NetworkAdapterError) {
                    return try await transport.sendPowerAction(
                        request.action,
                        requestID: request.requestID,
                        endpoint: wssEndpoint,
                        hostPublicKey: request.hostPublicKey,
                        timeoutSeconds: request.timeoutSeconds,
                        canSendPowerFrame: request.canSendPowerFrame
                    )
                } catch {
                    if case let .powerActionReplyUncertain(detail) = error {
                        recorder.recordErrorDetail(detail)
                    }
                    throw error
                }
            }
        )
        let outcome = await client.sendPowerAction(
            .sleep,
            routes: [
                .cloudflareNamedTunnel(hostname: "mac.example.com"),
                .localNetwork(host: "mac.local", port: 8443)
            ],
            hostPublicKey: hostPublicKey,
            hostAllowance: .personal,
            timeoutSeconds: 0.12
        )
        wssReplyHold.release()
        #expect(outcome == .replyUncertain)
        #expect(recorder.errorDetail?.contains("requestTimedOut") == true)
        #expect(recorder.attempted == ["wss:cf://mac.example.com"])
        #expect(wssHandlerCalls.withLock { $0 } == 1)
    }

    @Test("ClientTailnet waitUntilRunning bounds slow refresh [control:client-tailnet-wait-deadline]")
    func waitUntilRunningRespectsTimeoutAndCancellationOnSlowStatus() async throws {
        let starting = TailnetNodeStatus(
            backendState: .starting,
            signInURL: nil,
            selfNode: nil,
            homeRelayRegion: nil,
            peers: []
        )
        let running = try makeRunningTailnetStatus()

        try await withSlowRefreshCase(
            initial: starting,
            delayed: running,
            wait: { tailnet, _ in await tailnet.waitUntilRunning(timeoutSeconds: 0.125) },
            body: { clock, driver, waitTask in
                clock.advance(by: .milliseconds(124))
                #expect(clock.pendingSleepCount == 1)
                #expect(!driver.completed.isReleased)
                clock.advance(by: .milliseconds(1))
                try #require(clock.pendingSleepCount == 0)
                let ready = await waitTask.value
                try Task.checkCancellation()
                #expect(ready == false)
                #expect(!driver.completed.isReleased)
            }
        )

        try await withSlowRefreshCase(
            initial: starting,
            delayed: running,
            wait: { tailnet, origin in await tailnet.waitUntilRunning(until: origin + .milliseconds(125)) },
            body: { clock, driver, waitTask in
                clock.advance(by: .milliseconds(124))
                #expect(clock.pendingSleepCount == 1)
                #expect(!driver.completed.isReleased)
                clock.advance(by: .milliseconds(1))
                try #require(clock.pendingSleepCount == 0)
                let ready = await waitTask.value
                try Task.checkCancellation()
                #expect(ready == false)
                #expect(!driver.completed.isReleased)
            }
        )

        try await expectExpiredDeadlineSkipsRefresh(initial: starting, delayed: running)

        try await withSlowRefreshCase(
            initial: starting,
            delayed: running,
            wait: { tailnet, _ in await tailnet.waitUntilRunning(timeoutSeconds: 30.0) },
            body: { clock, driver, waitTask in
                waitTask.cancel()
                let cancelledReady = await waitTask.value
                try Task.checkCancellation()
                #expect(cancelledReady == false)
                #expect(!driver.completed.isReleased)
                #expect(clock.now == ManualTestClock.Instant(offset: .zero))
                #expect(clock.pendingSleepCount == 0)
            }
        )
    }
}
