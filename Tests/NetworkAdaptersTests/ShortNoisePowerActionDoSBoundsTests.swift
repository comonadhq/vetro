import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Short Noise Power Action DoS Bounds", .loopbackNetwork, .timeLimit(.minutes(1)))
struct ShortNoisePowerActionDoSBoundsTests {
    @Test(
        "Confirmation frames over 128 bytes fail before buffering [control:short-power-confirmation-bounds]"
    )
    func oversizedConfirmationRejectedBeforeBuffering() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeArbiter(hostKey: hostKey, peers: [clientKey.publicKey], handshakeTimeoutSeconds: 5.0)
        let powerCalls = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            powerCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let quicServer = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(handshakeTimeoutSeconds: 5.0)
        )
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }
        try await assertQuicOversizedConfirmationRejectedFast(
            port: quicPort,
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey,
            declaredLength: 2_000_000,
            bodyBytes: Data(repeating: 0xAA, count: 32)
        )
        try await assertQuicOversizedConfirmationRejectedFast(
            port: quicPort,
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey,
            declaredLength: 129,
            bodyBytes: Data(repeating: 0xBB, count: 129)
        )

        let wssServer = HostDualWebSocketServer(arbiter: arbiter, handshakeTimeoutSeconds: 5.0)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        try await assertDualWSSOversizedConfirmationRejectedFast(
            port: wssPort,
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey,
            declaredLength: 2_000_000,
            bodyBytes: Data(repeating: 0xAA, count: 32)
        )
        try await assertDualWSSOversizedConfirmationRejectedFast(
            port: wssPort,
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey,
            declaredLength: 129,
            bodyBytes: Data(repeating: 0xBB, count: 129)
        )
        try await assertDirectQuicConfirmationRejects129Bytes()
        try await assertDirectDualWSSConfirmationRejects129Bytes()
        #expect(powerCalls.withLock { $0 } == 0)
    }

    @Test(
        "Dual-WSS pre-auth control and media frames reject 2 MB headers [control:short-power-preauth-frame-bounds]"
    )
    func oversizedDualWSSPreAuthFramesRejectedBeforeBuffering() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeArbiter(hostKey: hostKey, peers: [clientKey.publicKey], handshakeTimeoutSeconds: 5.0)
        let wssServer = HostDualWebSocketServer(arbiter: arbiter, handshakeTimeoutSeconds: 5.0)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }

        let controlConn = try await ShortPowerDoSTestHelpers.openUpgradedLoopbackWebSocket(
            port: wssPort,
            path: HostDualWebSocketServer.controlPath
        )
        defer { controlConn.cancel() }
        let start = ContinuousClock.now
        try await ShortPowerDoSTestHelpers.sendRawData(
            ShortPowerDoSTestHelpers.makeTruncatedMaskedBinaryFrame(
                declaredLength: 2_000_000,
                bodyPrefix: Data(repeating: 0x04, count: 32)
            ),
            on: controlConn
        )
        let controlClosed = await ShortPowerDoSTestHelpers.waitForRejectionOrEOF(on: controlConn, timeoutSeconds: 1.5)
        #expect(controlClosed)
        #expect(ContinuousClock.now - start < .seconds(1.5))
        #expect(await wssServer.noiseHandshakeAttemptCount == 0)
        #expect(await arbiter.noiseHandshakeAttemptCount == 0)

        let mediaConn = try await ShortPowerDoSTestHelpers.openUpgradedLoopbackWebSocket(
            port: wssPort,
            path: HostDualWebSocketServer.mediaPath
        )
        defer { mediaConn.cancel() }
        let mediaStart = ContinuousClock.now
        try await ShortPowerDoSTestHelpers.sendRawData(
            ShortPowerDoSTestHelpers.makeTruncatedMaskedBinaryFrame(
                declaredLength: 2_000_000,
                bodyPrefix: Data(repeating: 0x01, count: 32)
            ),
            on: mediaConn
        )
        let mediaClosed = await ShortPowerDoSTestHelpers.waitForRejectionOrEOF(on: mediaConn, timeoutSeconds: 1.5)
        #expect(mediaClosed)
        #expect(ContinuousClock.now - mediaStart < .seconds(1.5))
    }

    @Test(
        "Power action message 1 over 256 bytes fails before Noise [control:short-power-message1-bounds]"
    )
    func oversizedPowerActionMessage1RejectedBeforeNoiseDecryption() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeArbiter(hostKey: hostKey, peers: [clientKey.publicKey], handshakeTimeoutSeconds: 5.0)
        let powerCalls = Mutex(0)
        await arbiter.setPowerActionHandler { request in
            powerCalls.withLock { $0 += 1 }
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        let valid257ByteMessage1 = try makeValidPowerActionMessage1(
            clientKey: clientKey,
            hostPublicKey: hostKey.publicKey,
            payloadCount: 161
        )
        try assertPowerActionCodecBoundaries(valid257ByteMessage1: valid257ByteMessage1)
        let raw0x04Wire = ShortPowerDoSTestHelpers.makeRawPowerActionWireMessage(noiseMessage1: valid257ByteMessage1)

        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }
        let quicOutcome = try await sendRawQuicPowerActionHeader(rawWire: raw0x04Wire, port: quicPort)
        #expect(quicOutcome == .rejectedBeforeNoise)

        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let tunnelWire = try ShortPowerDoSTestHelpers.makeRawPowerActionWireMessage(
            noiseMessage1: makeValidPowerActionMessage1(
                clientKey: clientKey,
                hostPublicKey: hostKey.publicKey,
                payloadCount: 161,
                over: .cloudflareNamedTunnel
            )
        )
        let wssOutcome = try await sendRawDualWSSPowerActionHeader(rawWire: tunnelWire, port: wssPort)
        #expect(wssOutcome == .rejectedBeforeNoise)
        #expect(await wssServer.noiseHandshakeAttemptCount == 0)

        try await assertArbiterRejectsOversizedPowerActionMessage1(
            arbiter: arbiter,
            oversizedMessage1: valid257ByteMessage1
        )
        #expect(await arbiter.noiseHandshakeAttemptCount == 0)
        #expect(powerCalls.withLock { $0 } == 0)

        let validClient = ClientQuicTransport(clientStaticKey: clientKey)
        let validID = UUID()
        let result = try await validClient.sendPowerAction(
            .lock,
            requestID: validID,
            host: "127.0.0.1",
            port: quicPort,
            hostPublicKey: hostKey.publicKey
        )
        #expect(result == PowerActionResult(requestID: validID, action: .lock, status: .done))
        #expect(await arbiter.noiseHandshakeAttemptCount == 1)
        #expect(powerCalls.withLock { $0 } == 1)
    }

    @Test(
        "Excess concurrent 0x04 handshakes fail busy without blocking Session [control:short-power-execution-cap]"
    )
    func concurrentPowerActionCapRejectsExcessWithoutBlockingSession() async throws {
        let hostKey = NoisePrivateKey()
        let sessionClientKey = NoisePrivateKey()
        let powerClientKey = NoisePrivateKey()
        let arbiter = makeArbiter(
            hostKey: hostKey,
            peers: [sessionClientKey.publicKey, powerClientKey.publicKey],
            handshakeTimeoutSeconds: 5.0
        )
        let latch = EntryCounterLatch()
        defer { latch.release() }
        await arbiter.setPowerActionHandler { request in
            await latch.recordEntryAndWait()
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }
        let quicServer = HostQuicServer(arbiter: arbiter)
        let quicPort = try await quicServer.listen(port: 0)
        defer { Task { await quicServer.stop() } }
        let wssServer = HostDualWebSocketServer(arbiter: arbiter)
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }

        let sessionClient = ClientQuicTransport(clientStaticKey: sessionClientKey)
        _ = try await sessionClient.connect(host: "127.0.0.1", port: quicPort, hostPublicKey: hostKey.publicKey)
        defer { Task { await sessionClient.close() } }
        _ = try await negotiateTestSession(
            on: arbiter,
            send: sessionClient.sendFrame,
            receive: sessionClient.receiveFrame
        )
        let originalSessionID = try #require(await arbiter.activeSessionID)

        let cap = HostSessionArbiter.defaultMaxConcurrentPowerActions
        let inFlightTasks = launchHeldPowerActions(
            count: cap,
            clientKey: powerClientKey,
            port: quicPort,
            hostPublicKey: hostKey.publicKey
        )
        await latch.waitForEntries(cap)
        let noiseAttemptsAtCap = await arbiter.noiseHandshakeAttemptCount
        try await assertExcessPowerActionsRejectedBusy(
            quicPort: quicPort,
            wssPort: wssPort,
            clientKey: powerClientKey,
            hostPublicKey: hostKey.publicKey
        )
        #expect(await arbiter.noiseHandshakeAttemptCount == noiseAttemptsAtCap)
        #expect(latch.entryCount == cap)
        #expect(await arbiter.activeSessionID == originalSessionID)
        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 77).encode())
        try await sessionClient.sendFrame(ping)

        latch.release()
        for task in inFlightTasks {
            #expect(try await task.value.status == .done)
        }
        try await assertFollowUpQuicLockSucceeds(
            clientKey: powerClientKey,
            port: quicPort,
            hostPublicKey: hostKey.publicKey
        )
    }

    @Test("Unauthenticated caps close excess on Dual-WSS and QUIC [control:short-power-unauth-connection-cap]")
    func unauthenticatedConnectionCapClosesExcessAndRecovers() async throws {
        let hostKey = NoisePrivateKey()
        let sessionKey = NoisePrivateKey()
        let powerKey = NoisePrivateKey()
        let arbiter = makeArbiter(
            hostKey: hostKey,
            peers: [sessionKey.publicKey, powerKey.publicKey],
            handshakeTimeoutSeconds: 10.0
        )
        await arbiter.setPowerActionHandler { request in
            PowerActionResult(requestID: request.requestID, action: request.action, status: .done)
        }

        try await assertDualWSSUnauthenticatedCap(
            arbiter: arbiter,
            hostKey: hostKey,
            sessionKey: sessionKey,
            powerKey: powerKey
        )
        try await assertQuicUnauthenticatedCap(
            arbiter: arbiter,
            hostKey: hostKey,
            sessionKey: sessionKey,
            powerKey: powerKey
        )
    }

    @Test("Dual-WSS completes Session and probe with maxUnauthenticatedConnections of 1")
    func dualWSSSessionAndProbeSucceedWithLimitOfOne() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let arbiter = makeArbiter(hostKey: hostKey, peers: [clientKey.publicKey], handshakeTimeoutSeconds: 5.0)
        let wssServer = HostDualWebSocketServer(
            arbiter: arbiter,
            mediaBindTimeoutSeconds: 1.5,
            handshakeTimeoutSeconds: 2.0,
            maxUnauthenticatedConnections: 1
        )
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: wssPort)

        let probeClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        _ = try await probeClient.probe(endpoint: endpoint, hostPublicKey: hostKey.publicKey, timeoutSeconds: 2.0)

        let sessionClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        _ = try await sessionClient.connect(endpoint: endpoint, hostPublicKey: hostKey.publicKey, timeoutSeconds: 2.0)
        defer { Task { await sessionClient.close() } }
        _ = try await negotiateTestSession(
            on: arbiter,
            send: sessionClient.sendFrame,
            receive: sessionClient.receiveFrame
        )
        let ping = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 99).encode())
        try await sessionClient.sendFrame(ping)
        let drained = await ShortPowerDoSTestHelpers.waitUntil(timeoutSeconds: 2.0) {
            await wssServer.activeUnauthenticatedConnectionCount == 0
        }
        #expect(drained)
        #expect(await wssServer.rejectedUnauthenticatedConnectionCount == 0)
    }

    @Test("Rejection helpers return false on valid QUIC ready and split WebSocket ready frames")
    func rejectionHelpersRejectSuccessfulRepliesAndSplitFrames() async throws {
        try await assertQuicRejectionHelperReturnsFalseOnReady()
        try await assertWebSocketRejectionHelperReturnsFalseOnSplitReady()
    }
}
