import CapturePipeline
import CoreProtocol
import CoreVideo
import CryptoNoise
import Foundation
import InputEngine
import RateControl
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("TransportIntegration Dual-WSS 2 Percent Loss Congestion and Click Latency")
struct TransportIntegrationCongestionTests {
    @Test("2 percent Dual-WSS loss adapts bitrate and holds click p95 under 80 ms [control:fo-tunnel-congestion]")
    func seededTwoPercentLossHoldsClickP95Under80msAndAdaptsBitrate() async throws {
        let harness = try await startCongestionHarness()
        defer { harness.stop() }

        let initialBitrate = try #require(await harness.coordinator.currentTargetBitrateBps)
        harness.proxy.setImpairmentEnabled(true)

        let videoPump = startSustainedVideoPump(source: harness.captureSource)
        let congestionSampler = startLiveCongestionSampler(
            arbiter: harness.arbiter,
            coordinator: harness.coordinator,
            sessionID: harness.sessionID
        )
        defer {
            videoPump.cancel()
            congestionSampler.cancel()
        }

        let measurement = try await runClickBenchmark(
            client: harness.client,
            injector: harness.injector,
            warmupClicks: 20,
            measuredClicks: 200,
            ackTimeout: .milliseconds(500)
        )
        let stats = harness.proxy.stats()
        #expect(stats.clientToHostDroppedPackets > 0)
        #expect(stats.hostToClientDroppedPackets > 0)
        #expect(stats.clientToHostRetransmissions > 0)
        #expect(stats.hostToClientRetransmissions > 0)
        #expect((0.015 ... 0.025).contains(stats.clientToHostDropRate))
        #expect((0.015 ... 0.025).contains(stats.hostToClientDropRate))

        let samplerSnapshot = await waitForLiveAdaptationAndKeyframe(
            encoder: harness.encoder,
            initialBitrate: initialBitrate,
            arbiter: harness.arbiter,
            sessionID: harness.sessionID
        )
        #expect(samplerSnapshot.didReduceBitrate)
        #expect(samplerSnapshot.emittedKeyframes >= 2)
        #expect(samplerSnapshot.observedControlRTT)
        #expect(measurement.decodedVideoKeyframes >= 2)

        let evaluation = ClickLatencyAcceptanceEvaluator.evaluate(
            expectedClicks: 200,
            ackedPongs: measurement.measuredLatenciesMs.count,
            injectedClickDownUpPairs: measurement.correlatedMeasuredInjections,
            latenciesMs: measurement.measuredLatenciesMs
        )
        guard case let .passed(p95Ms) = evaluation else {
            Issue.record("Expected click acceptance pass, got \(evaluation)")
            return
        }
        #expect(p95Ms < ClickLatencyAcceptanceEvaluator.maxAllowedP95Ms)
    }

    @Test("Live benchmark negative controls fail on missing pong, rejected injection, and exact 80 ms p95")
    func negativeControlsFailAcceptanceEvaluator() async throws {
        let missingPongHarness = try await startCongestionHarness(suppressPongTag: 4)
        defer { missingPongHarness.stop() }
        let missingMeasurement = try await runClickBenchmark(
            client: missingPongHarness.client,
            injector: missingPongHarness.injector,
            warmupClicks: 1,
            measuredClicks: 6,
            ackTimeout: .milliseconds(120)
        )
        let missingResult = ClickLatencyAcceptanceEvaluator.evaluate(
            expectedClicks: 6,
            ackedPongs: missingMeasurement.measuredLatenciesMs.count,
            injectedClickDownUpPairs: missingMeasurement.correlatedMeasuredInjections,
            latenciesMs: missingMeasurement.measuredLatenciesMs
        )
        #expect(missingResult == .failed(.missingPong))

        let rejectedHarness = try await startCongestionHarness(failOnMouseDownNumber: 4)
        defer { rejectedHarness.stop() }
        let rejectedMeasurement = try await runClickBenchmark(
            client: rejectedHarness.client,
            injector: rejectedHarness.injector,
            warmupClicks: 1,
            measuredClicks: 6,
            ackTimeout: .milliseconds(300)
        )
        let rejectedResult = ClickLatencyAcceptanceEvaluator.evaluate(
            expectedClicks: 6,
            ackedPongs: rejectedMeasurement.measuredLatenciesMs.count,
            injectedClickDownUpPairs: rejectedMeasurement.correlatedMeasuredInjections,
            latenciesMs: rejectedMeasurement.measuredLatenciesMs
        )
        #expect(rejectedResult == .failed(.missingHostInjection))

        var exactBoundary = Array(repeating: 15.0, count: 189)
        exactBoundary.append(contentsOf: Array(repeating: 80.0, count: 11))
        #expect(ClickLatencyAcceptanceEvaluator.nearestRankP95(samplesMs: exactBoundary) == 80.0)
        let boundaryResult = ClickLatencyAcceptanceEvaluator.evaluate(
            expectedClicks: 200,
            ackedPongs: 200,
            injectedClickDownUpPairs: 200,
            latenciesMs: exactBoundary
        )
        #expect(boundaryResult == .failed(.latencyExceeded))
    }
}

private extension TransportIntegrationCongestionTests {
    struct CongestionHarness {
        let arbiter: HostSessionArbiter
        let server: HostDualWebSocketServer
        let proxy: SeededPacketLossProxy
        let client: ClientDualWebSocketTransport
        let injector: CongestionRecordingInjector
        let captureSource: CongestionStubCaptureSource
        let encoder: CongestionScriptedEncoder
        let coordinator: CaptureSessionCoordinator
        let sessionID: UUID

        func stop() {
            let coordinatorRef = coordinator
            let ownerID = sessionID
            let clientRef = client
            let serverRef = server
            proxy.stop()
            Task {
                await coordinatorRef.stop(ownerID: ownerID)
                await clientRef.close()
                await serverRef.stop()
            }
        }
    }

    struct ClickBenchmarkMeasurement {
        let measuredLatenciesMs: [Double]
        let correlatedMeasuredInjections: Int
        let decodedVideoKeyframes: Int
    }

    struct LiveAdaptationSnapshot {
        let didReduceBitrate: Bool
        let emittedKeyframes: Int
        let observedControlRTT: Bool
    }

    func startCongestionHarness(
        suppressPongTag: UInt64? = nil,
        failOnMouseDownNumber: Int? = nil
    ) async throws -> CongestionHarness {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let fastHeartbeat = ControlHeartbeatPolicy(interval: .milliseconds(80), timeout: .seconds(3))
        let arbiter = try await makeCongestionArbiter(
            hostKey: hostKey,
            clientKey: clientKey,
            heartbeat: fastHeartbeat
        )
        let injector = CongestionRecordingInjector(failOnMouseDownNumber: failOnMouseDownNumber)
        let inputEngine = InputEngine(injector: injector, permissionChecker: CongestionTrustedPermissionChecker())
        await wireCongestionHostHandlers(
            arbiter: arbiter,
            inputEngine: inputEngine,
            suppressPongTag: suppressPongTag
        )

        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        await installMediaBackpressure(on: server)
        let originPort = try await server.listen(port: 0)
        let proxy = SeededPacketLossProxy(targetPort: originPort, seed: 20_261_202, blockSize: 50)
        let proxyPort = try await proxy.start()

        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: fastHeartbeat)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: proxyPort),
            hostPublicKey: hostKey.publicKey
        )
        let sessionID = try #require(await arbiter.activeSessionID)
        let captureSource = CongestionStubCaptureSource()
        let encoder = CongestionScriptedEncoder()
        let coordinator = try await startCongestionCapture(
            source: captureSource,
            encoder: encoder,
            arbiter: arbiter,
            sessionID: sessionID
        )
        return CongestionHarness(
            arbiter: arbiter,
            server: server,
            proxy: proxy,
            client: client,
            injector: injector,
            captureSource: captureSource,
            encoder: encoder,
            coordinator: coordinator,
            sessionID: sessionID
        )
    }

    func makeCongestionArbiter(
        hostKey: NoisePrivateKey,
        clientKey: NoisePrivateKey,
        heartbeat: ControlHeartbeatPolicy
    ) async throws -> HostSessionArbiter {
        let peerStore = InMemoryPeerStore()
        try await peerStore.savePeer(
            PairedPeer(id: "c1", name: "Client", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        )
        return HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            defaultInputEnabled: true,
            controlHeartbeatPolicy: heartbeat
        )
    }

    func installMediaBackpressure(on server: HostDualWebSocketServer) async {
        let mediaBackpressureCount = Mutex<UInt64>(0)
        await server.setMediaWriteInterceptor { ciphertext, stream throws(NetworkAdapterError) in
            let writeIndex = mediaBackpressureCount.withLock { count -> UInt64 in
                count &+= 1
                return count
            }
            if writeIndex % 15 == 5 {
                try? await Task.sleep(for: .milliseconds(45))
            }
            try await stream.sendBinaryMessage(ciphertext)
        }
    }

    func startCongestionCapture(
        source: CongestionStubCaptureSource,
        encoder: CongestionScriptedEncoder,
        arbiter: HostSessionArbiter,
        sessionID: UUID
    ) async throws -> CaptureSessionCoordinator {
        let coordinator = CaptureSessionCoordinator(captureSource: source, encoderFactory: { _ in encoder })
        _ = try await coordinator.start(
            ownerID: sessionID,
            displayID: 1,
            codec: .hevc,
            profile: .cloudflareTunnel,
            onEncodedPacket: { packet in
                guard let payload = try? packet.encode(),
                      let frame = try? WireFrame(channel: .video, payload: payload)
                else {
                    return
                }
                try? await arbiter.sendFrame(frame, forSession: sessionID)
            }
        )
        return coordinator
    }

    func wireCongestionHostHandlers(
        arbiter: HostSessionArbiter,
        inputEngine: InputEngine,
        suppressPongTag: UInt64?
    ) async {
        await arbiter.setSessionEventHandler { event in
            switch event {
            case let .connected(session):
                await inputEngine.activateSession(session.sessionID, inputEnabled: true)
            case let .disconnected(sessionID, _, _):
                await inputEngine.endSession(sessionID, reason: .disconnect)
            }
        }
        await arbiter.setFrameHandler { sessionID, action, host in
            switch action {
            case let .acceptInput(event):
                if let phase = await host.sessionPhase(for: sessionID) {
                    try? await inputEngine.handleInput(event, sessionID: sessionID, sessionPhase: phase)
                }
            case let .acceptControl(.ping(timestampMs)):
                if let suppressPongTag, timestampMs == suppressPongTag {
                    return
                }
                if let pongPayload = try? ControlMessage.pong(timestampMs: timestampMs).encode(),
                   let frame = try? WireFrame(channel: .control, payload: pongPayload) {
                    try? await host.sendFrame(frame, forSession: sessionID)
                }
            default:
                break
            }
        }
    }

    func startSustainedVideoPump(source: CongestionStubCaptureSource) -> Task<Void, Never> {
        Task {
            guard let buffer = try? makeCongestionPixelBuffer() else {
                return
            }
            var timestampUs: UInt64 = 1000
            while !Task.isCancelled {
                await source.emit(buffer, timestampUs: timestampUs)
                timestampUs &+= 16000
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func startLiveCongestionSampler(
        arbiter: HostSessionArbiter,
        coordinator: CaptureSessionCoordinator,
        sessionID: UUID
    ) -> Task<Void, Never> {
        Task {
            var previousDropped: UInt64 = 0
            var previousSent: UInt64 = 0
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(40))
                } catch {
                    return
                }
                guard let sample = await arbiter.tunnelCongestion(forSession: sessionID) else {
                    continue
                }
                let droppedDelta = sample.droppedMediaFrames >= previousDropped
                    ? sample.droppedMediaFrames - previousDropped
                    : sample.droppedMediaFrames
                let sentDelta = sample.sentMediaFrames >= previousSent
                    ? sample.sentMediaFrames - previousSent
                    : sample.sentMediaFrames
                previousDropped = sample.droppedMediaFrames
                previousSent = sample.sentMediaFrames
                let hasMedia = droppedDelta > 0 || sentDelta > 0
                let hasGap = sample.videoRecovery == .needsKeyframe
                guard sample.controlRTTMs != nil || hasMedia || sample.pendingMediaFrames > 0 || hasGap else {
                    continue
                }
                let lossRatio: Double? = hasMedia
                    ? CongestionSnapshot.windowDropRatio(droppedDelta: droppedDelta, sentDelta: sentDelta)
                    : nil
                let snapshot = CongestionSnapshot(
                    rttMs: sample.controlRTTMs,
                    pendingMediaFrames: sample.pendingMediaFrames,
                    packetLossRatio: lossRatio,
                    hasUnrecoveredGap: hasGap
                )
                _ = await coordinator.reportCongestion(snapshot, ownerID: sessionID)
            }
        }
    }

    func waitForLiveAdaptationAndKeyframe(
        encoder: CongestionScriptedEncoder,
        initialBitrate: Int,
        arbiter: HostSessionArbiter,
        sessionID: UUID
    ) async -> LiveAdaptationSnapshot {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            let bitrates = await encoder.updatedBitrates
            let keyframes = await encoder.emittedKeyframes
            let rtt = await arbiter.tunnelCongestion(forSession: sessionID)?.controlRTTMs
            if bitrates.contains(where: { $0 < initialBitrate }), keyframes >= 2, rtt != nil {
                return LiveAdaptationSnapshot(
                    didReduceBitrate: true,
                    emittedKeyframes: keyframes,
                    observedControlRTT: true
                )
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let bitrates = await encoder.updatedBitrates
        let keyframes = await encoder.emittedKeyframes
        let rtt = await arbiter.tunnelCongestion(forSession: sessionID)?.controlRTTMs
        return LiveAdaptationSnapshot(
            didReduceBitrate: bitrates.contains(where: { $0 < initialBitrate }),
            emittedKeyframes: keyframes,
            observedControlRTT: rtt != nil
        )
    }

    func runClickBenchmark(
        client: ClientDualWebSocketTransport,
        injector: CongestionRecordingInjector,
        warmupClicks: Int,
        measuredClicks: Int,
        ackTimeout: Duration
    ) async throws -> ClickBenchmarkMeasurement {
        var measuredLatenciesMs: [Double] = []
        measuredLatenciesMs.reserveCapacity(measuredClicks)
        var correlatedMeasuredInjections = 0
        var decodedKeyframes = 0
        let totalClicks = warmupClicks + measuredClicks

        for index in 1 ... totalClicks {
            let clickTag = UInt64(index)
            let normalizedX = Float((Double(index) + 0.5) / Double(totalClicks + 1))
            let expectedPoint = DisplayBounds.defaultBounds.point(normalizedX: normalizedX, normalizedY: 0.5)
            let down = try InputEvent.pointerButton(
                button: .left,
                isDown: true,
                normalizedX: normalizedX,
                normalizedY: 0.5
            ).encode()
            let up = try InputEvent.pointerButton(
                button: .left,
                isDown: false,
                normalizedX: normalizedX,
                normalizedY: 0.5
            ).encode()
            let ping = try ControlMessage.ping(timestampMs: clickTag).encode()

            let startedAt = ContinuousClock.now
            try await client.sendFrame(WireFrame(channel: .input, payload: down))
            try await client.sendFrame(WireFrame(channel: .input, payload: up))
            try await client.sendFrame(WireFrame(channel: .control, payload: ping))

            let ack = await awaitCorrelatedPong(client: client, expectedTag: clickTag, timeout: ackTimeout)
            decodedKeyframes += ack.videoKeyframes
            guard ack.matched else {
                break
            }
            let elapsed = startedAt.duration(to: .now)
            let ms = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            if index > warmupClicks {
                measuredLatenciesMs.append(ms)
                if injector.hasExactInjectedPair(atX: expectedPoint.x, y: expectedPoint.y) {
                    correlatedMeasuredInjections += 1
                }
            }
        }
        return ClickBenchmarkMeasurement(
            measuredLatenciesMs: measuredLatenciesMs,
            correlatedMeasuredInjections: correlatedMeasuredInjections,
            decodedVideoKeyframes: decodedKeyframes
        )
    }

    func awaitCorrelatedPong(
        client: ClientDualWebSocketTransport,
        expectedTag: UInt64,
        timeout: Duration
    ) async -> (matched: Bool, videoKeyframes: Int) {
        let keyframes = Mutex(0)
        let deadline = ContinuousClock.now + timeout
        let matched = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    guard let frame = try? await client.receiveFrame() else {
                        return false
                    }
                    if frame.channel == .video,
                       let packet = try? VideoFramePacket.decode(frame.payload),
                       packet.isKeyframe {
                        keyframes.withLock { $0 += 1 }
                        continue
                    }
                    if frame.channel == .control,
                       let message = try? ControlMessage.decode(frame.payload),
                       case let .pong(ackTag) = message,
                       ackTag == expectedTag {
                        return true
                    }
                }
                return false
            }
            group.addTask {
                let remaining = deadline - ContinuousClock.now
                if remaining > .zero {
                    try? await Task.sleep(for: remaining)
                }
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        return (matched, keyframes.withLock { $0 })
    }
}
