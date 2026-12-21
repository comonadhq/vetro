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

@Suite(
    "TransportIntegration Dual-WSS 2 Percent Loss Congestion and Click Latency",
    .loopbackNetwork,
    .timeLimit(.minutes(1))
)
struct TransportIntegrationCongestionTests {
    @Test("2 percent Dual-WSS loss adapts bitrate and holds click p95 under 80 ms [control:fo-tunnel-congestion]")
    func seededTwoPercentLossHoldsClickP95Under80msAndAdaptsBitrate() async throws {
        try await withCongestionHarness { harness in
            let initialBitrate = try #require(await harness.coordinator.currentTargetBitrateBps)
            harness.proxy.setImpairmentEnabled(true)

            let videoPump = startSustainedVideoPump(source: harness.captureSource)
            let congestionSampler = startLiveCongestionSampler(
                arbiter: harness.arbiter,
                coordinator: harness.coordinator,
                sessionID: harness.sessionID
            )
            let outcome: Result<CongestionBenchmarkRun, any Error>
            do {
                let videoTracker = CongestionVideoTracker()
                let measurement = try await runClickBenchmark(
                    harness: harness,
                    videoTracker: videoTracker,
                    warmupClicks: 20,
                    measuredClicks: 200,
                    ackTimeout: .milliseconds(500)
                )
                let duringBenchmarkVideo = videoTracker.snapshot()
                #expect(duringBenchmarkVideo.decodedInitialKeyframes == 0)
                #expect(duringBenchmarkVideo.decodedPostGapPictures.isEmpty)
                #expect(duringBenchmarkVideo.decodeFailures == 0)
                let stats = harness.proxy.stats()
                let samplerSnapshot = await waitForLiveAdaptationAndKeyframe(
                    harness: harness,
                    initialBitrate: initialBitrate,
                    videoTracker: videoTracker
                )
                outcome = .success(
                    CongestionBenchmarkRun(
                        measurement: measurement,
                        samplerSnapshot: samplerSnapshot,
                        stats: stats
                    )
                )
            } catch {
                outcome = .failure(error)
            }
            videoPump.cancel()
            congestionSampler.cancel()
            await videoPump.value
            await congestionSampler.value
            let run = try outcome.get()
            try assertCongestionBenchmarkPassed(
                run: run,
                recordedEventCount: harness.injector.recordedEventCount
            )
        }
    }

    @Test("Live benchmark negative controls fail on missing pong, rejected injection, and exact 80 ms p95")
    func negativeControlsFailAcceptanceEvaluator() async throws {
        let missingMeasurement = try await withCongestionHarness(suppressPongTag: 4) { missingPongHarness in
            try await runClickBenchmark(
                harness: missingPongHarness,
                videoTracker: nil,
                warmupClicks: 1,
                measuredClicks: 6,
                ackTimeout: .milliseconds(120)
            )
        }
        let missingResult = ClickLatencyAcceptanceEvaluator.evaluate(
            expectedClicks: 6,
            ackedPongs: missingMeasurement.measuredLatenciesMs.count,
            injectedClickDownUpPairs: missingMeasurement.correlatedMeasuredInjections,
            latenciesMs: missingMeasurement.measuredLatenciesMs
        )
        #expect(missingResult == .failed(.missingPong))

        let rejectedMeasurement = try await withCongestionHarness(failOnMouseDownNumber: 4) { rejectedHarness in
            try await runClickBenchmark(
                harness: rejectedHarness,
                videoTracker: nil,
                warmupClicks: 1,
                measuredClicks: 6,
                ackTimeout: .milliseconds(300)
            )
        }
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

        let fabricatedPacket = try VideoFramePacket(
            sequence: 5,
            timestampUs: 5000,
            codec: .hevc,
            isKeyframe: true,
            width: 640,
            height: 360,
            payload: Data([0x00, 0x00, 0x00, 0x01, 0x26, 0x5A, 0x5A, 0x5A])
        )
        #expect(CongestionVideoDecoder.decodeKeyframe(fabricatedPacket) == nil)

        let duplicateInjector = CongestionRecordingInjector()
        try duplicateInjector.inject(.mouseButton(button: .left, isDown: true, x: 250, y: 180))
        try duplicateInjector.inject(.mouseButton(button: .left, isDown: false, x: 250, y: 180))
        try duplicateInjector.inject(.mouseButton(button: .left, isDown: true, x: 250, y: 180))
        try duplicateInjector.inject(.mouseButton(button: .left, isDown: false, x: 250, y: 180))
        #expect(!duplicateInjector.hasExactInjectedPair(atX: 250, y: 180))
    }
}

private extension TransportIntegrationCongestionTests {
    func withCongestionHarness<T>(
        suppressPongTag: UInt64? = nil,
        failOnMouseDownNumber: Int? = nil,
        body: (CongestionHarness) async throws -> T
    ) async throws -> T {
        let harness = try await startCongestionHarness(
            suppressPongTag: suppressPongTag,
            failOnMouseDownNumber: failOnMouseDownNumber
        )
        let outcome: Result<T, any Error>
        do {
            outcome = try await .success(body(harness))
        } catch {
            outcome = .failure(error)
        }
        await harness.stop()
        return try outcome.get()
    }

    func assertCongestionBenchmarkPassed(
        run: CongestionBenchmarkRun,
        recordedEventCount: Int
    ) throws {
        let stats = run.stats
        let samplerSnapshot = run.samplerSnapshot
        let measurement = run.measurement
        #expect(stats.clientToHostDroppedPackets > 0)
        #expect(stats.hostToClientDroppedPackets > 0)
        #expect(stats.clientToHostRetransmissions > 0)
        #expect(stats.hostToClientRetransmissions > 0)
        #expect((0.015 ... 0.025).contains(stats.clientToHostDropRate))
        #expect((0.015 ... 0.025).contains(stats.hostToClientDropRate))
        #expect(samplerSnapshot.didReduceBitrate)
        #expect(samplerSnapshot.emittedKeyframes >= 2)
        #expect(samplerSnapshot.observedControlRTT)
        #expect(samplerSnapshot.videoSnapshot.sawSequenceGap)
        #expect(samplerSnapshot.videoSnapshot.decodeFailures == 0)
        let recoveredPicture = try #require(samplerSnapshot.videoSnapshot.decodedPostGapPictures.first)
        #expect(recoveredPicture.sequence > 0)
        #expect(recoveredPicture.width == 640)
        #expect(recoveredPicture.height == 360)
        let evaluation = ClickLatencyAcceptanceEvaluator.evaluate(
            expectedClicks: 200,
            ackedPongs: measurement.measuredLatenciesMs.count,
            injectedClickDownUpPairs: measurement.correlatedMeasuredInjections,
            latenciesMs: measurement.measuredLatenciesMs
        )
        #expect(recordedEventCount == 440)
        guard case let .passed(p95Ms) = evaluation else {
            Issue.record("Expected click acceptance pass, got \(evaluation)")
            return
        }
        #expect(p95Ms < ClickLatencyAcceptanceEvaluator.maxAllowedP95Ms)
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
        let inputEngine = InputEngine(
            injector: injector,
            permissionChecker: CongestionTrustedPermissionChecker(),
            sessionSecurityChecker: CongestionUnlockedSecurityChecker()
        )
        await wireCongestionHostHandlers(
            arbiter: arbiter,
            inputEngine: inputEngine,
            suppressPongTag: suppressPongTag
        )

        let server = HostDualWebSocketServer(arbiter: arbiter, routeMode: .namedTunnel(accessValidator: nil))
        await installMediaBackpressure(on: server)
        let originPort = try await server.listen(port: 0)
        let proxy = SeededPacketLossProxy(targetPort: originPort, seed: 20_261_202, blockSize: 50)
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey, heartbeatPolicy: fastHeartbeat)
        do {
            let proxyPort = try await proxy.start()
            _ = try await client.connect(
                endpoint: DualWebSocketEndpoint(loopbackPort: proxyPort),
                hostPublicKey: hostKey.publicKey
            )
            let sessionID = try #require(await arbiter.waitForActiveSessionID())
            try await negotiateTestSession(on: arbiter, send: client.sendFrame, receive: client.receiveFrame)
            let captureSource = CongestionStubCaptureSource()
            let encoderProbe = CongestionEncoderProbe()
            let coordinator = try await startCongestionCapture(
                source: captureSource,
                encoderProbe: encoderProbe,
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
                encoderProbe: encoderProbe,
                coordinator: coordinator,
                sessionID: sessionID
            )
        } catch {
            proxy.stop()
            await client.close()
            await server.stop()
            throw error
        }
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
        await server.setMediaWriteInterceptor { _, ciphertext, stream throws(NetworkAdapterError) in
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
        encoderProbe: CongestionEncoderProbe,
        arbiter: HostSessionArbiter,
        sessionID: UUID
    ) async throws -> CaptureSessionCoordinator {
        let coordinator = CaptureSessionCoordinator(
            captureSource: source,
            encoderFactory: { config throws(CaptureError) in
                try CongestionRecordingVideoEncoder(configuration: config, probe: encoderProbe)
            }
        )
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
            case let .acceptInput(surfaceInput):
                if let phase = await host.sessionPhase(for: sessionID) {
                    try? await inputEngine.handleInput(surfaceInput.event, sessionID: sessionID, sessionPhase: phase)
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

    func waitForLiveAdaptationAndKeyframe(
        harness: CongestionHarness,
        initialBitrate: Int,
        videoTracker: CongestionVideoTracker
    ) async -> LiveAdaptationSnapshot {
        let drainTask = Task {
            while !Task.isCancelled {
                guard let frame = try? await harness.client.receiveFrame() else {
                    return
                }
                if frame.channel == .video,
                   let packet = try? VideoFramePacket.decode(frame.payload) {
                    videoTracker.observe(packet)
                }
            }
        }
        defer { drainTask.cancel() }

        while !Task.isCancelled {
            let bitrates = await harness.encoderProbe.updatedBitrates
            let keyframes = await harness.encoderProbe.emittedKeyframes
            let rtt = await harness.arbiter.tunnelCongestion(forSession: harness.sessionID)?.controlRTTMs
            let videoSnapshot = videoTracker.decodePendingAndSnapshot()
            let didReduce = didBitrateDecrease(initial: initialBitrate, updates: bitrates)
            if didReduce,
               keyframes >= 2,
               rtt != nil,
               videoSnapshot.sawSequenceGap,
               !videoSnapshot.decodedPostGapPictures.isEmpty {
                return LiveAdaptationSnapshot(
                    didReduceBitrate: true,
                    emittedKeyframes: keyframes,
                    observedControlRTT: true,
                    videoSnapshot: videoSnapshot
                )
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let bitrates = await harness.encoderProbe.updatedBitrates
        let keyframes = await harness.encoderProbe.emittedKeyframes
        let rtt = await harness.arbiter.tunnelCongestion(forSession: harness.sessionID)?.controlRTTMs
        return LiveAdaptationSnapshot(
            didReduceBitrate: didBitrateDecrease(initial: initialBitrate, updates: bitrates),
            emittedKeyframes: keyframes,
            observedControlRTT: rtt != nil,
            videoSnapshot: videoTracker.decodePendingAndSnapshot()
        )
    }

    func runClickBenchmark(
        harness: CongestionHarness,
        videoTracker: CongestionVideoTracker?,
        warmupClicks: Int,
        measuredClicks: Int,
        ackTimeout: Duration
    ) async throws -> ClickBenchmarkMeasurement {
        var measuredLatenciesMs: [Double] = []
        measuredLatenciesMs.reserveCapacity(measuredClicks)
        var correlatedMeasuredInjections = 0
        let totalClicks = warmupClicks + measuredClicks

        for index in 1 ... totalClicks {
            let clickTag = UInt64(index)
            let normalizedX = Float((Double(index) + 0.5) / Double(totalClicks + 1))
            let expectedPoint = DisplayBounds.defaultBounds.point(normalizedX: normalizedX, normalizedY: 0.5)
            let down = try SurfaceInput(
                surfaceRevision: 1,
                event: .pointerButton(
                    button: .left,
                    isDown: true,
                    normalizedX: normalizedX,
                    normalizedY: 0.5
                )
            ).encode()
            let up = try SurfaceInput(
                surfaceRevision: 1,
                event: .pointerButton(
                    button: .left,
                    isDown: false,
                    normalizedX: normalizedX,
                    normalizedY: 0.5
                )
            ).encode()
            let ping = try ControlMessage.ping(timestampMs: clickTag).encode()

            let startedAt = ContinuousClock.now
            try await harness.client.sendFrame(WireFrame(channel: .input, payload: down))
            try await harness.client.sendFrame(WireFrame(channel: .input, payload: up))
            try await harness.client.sendFrame(WireFrame(channel: .control, payload: ping))

            let matched = await awaitCorrelatedPong(
                client: harness.client,
                expectedTag: clickTag,
                timeout: ackTimeout,
                videoTracker: videoTracker
            )
            guard matched else {
                break
            }
            let elapsed = startedAt.duration(to: .now)
            let ms = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            if index > warmupClicks {
                measuredLatenciesMs.append(ms)
                if harness.injector.hasExactInjectedPair(atX: expectedPoint.x, y: expectedPoint.y) {
                    correlatedMeasuredInjections += 1
                }
            }
        }
        return ClickBenchmarkMeasurement(
            measuredLatenciesMs: measuredLatenciesMs,
            correlatedMeasuredInjections: correlatedMeasuredInjections
        )
    }

    func awaitCorrelatedPong(
        client: ClientDualWebSocketTransport,
        expectedTag: UInt64,
        timeout: Duration,
        videoTracker: CongestionVideoTracker?
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    guard let frame = try? await client.receiveFrame() else { return false }
                    if frame.channel == .video, let packet = try? VideoFramePacket.decode(frame.payload) {
                        videoTracker?.observe(packet)
                        continue
                    }
                    if frame.channel == .control, let message = try? ControlMessage.decode(frame.payload),
                       case let .pong(ackTag) = message, ackTag == expectedTag {
                        return true
                    }
                }
                return false
            }
            group.addTask {
                let remaining = deadline - ContinuousClock.now
                if remaining > .zero { try? await Task.sleep(for: remaining) }
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}
