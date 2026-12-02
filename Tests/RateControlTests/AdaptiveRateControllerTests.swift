import Testing
@testable import RateControl

@Suite("AdaptiveRateController Congestion and Recovery Laws")
struct AdaptiveRateControllerTests {
    @Test("Cloudflare Tunnel drops stale delta frames at queue depth 1 and requests IDR once drained")
    func tunnelSingleFrameDropAndKeyframeRecovery() {
        var controller = AdaptiveRateController(profile: .cloudflareTunnel)
        let initialBitrate = controller.currentBitrateBps

        let congested = controller.evaluate(
            CongestionSnapshot(rttMs: 90, pendingMediaFrames: 1, packetLossRatio: 0)
        )
        #expect(congested.frameAction == .dropDeltaAndWaitForKeyframe)
        #expect(congested.targetBitrateBps < initialBitrate)

        let recovered = controller.evaluate(
            CongestionSnapshot(rttMs: 65, pendingMediaFrames: 0, packetLossRatio: 0)
        )
        #expect(recovered.frameAction == .forceKeyframe)

        let steady = controller.evaluate(
            CongestionSnapshot(rttMs: 60, pendingMediaFrames: 0, packetLossRatio: 0)
        )
        #expect(steady.frameAction == .send)
    }

    @Test("Bitrate and FPS stay strictly within profile bounds under sustained extremes", arguments: [
        TransportProfile.localNetwork,
        TransportProfile.tailscaleDirect,
        TransportProfile.cloudflareTunnel
    ])
    func bitrateAndFPSStayClamped(profile: TransportProfile) {
        var controller = AdaptiveRateController(profile: profile)

        for _ in 0 ..< 40 {
            let decision = controller.evaluate(
                CongestionSnapshot(rttMs: 500, pendingMediaFrames: 5, packetLossRatio: 0.25)
            )
            #expect(decision.targetBitrateBps >= profile.minBitrateBps)
            #expect(decision.targetBitrateBps <= profile.maxBitrateBps)
            #expect(decision.targetFPS >= AdaptiveRateController.minFPS)
            #expect(decision.targetFPS <= profile.maxFPS)
        }

        for _ in 0 ..< 40 {
            let decision = controller.evaluate(
                CongestionSnapshot(rttMs: 5, pendingMediaFrames: 0, packetLossRatio: 0)
            )
            #expect(decision.targetBitrateBps >= profile.minBitrateBps)
            #expect(decision.targetBitrateBps <= profile.maxBitrateBps)
            #expect(decision.targetFPS >= AdaptiveRateController.minFPS)
            #expect(decision.targetFPS <= profile.maxFPS)
        }
        #expect(controller.currentBitrateBps == profile.maxBitrateBps)
        #expect(controller.currentFPS == profile.maxFPS)
    }

    @Test("Exact 2 percent packet loss triggers tunnel bitrate and FPS backoff")
    func exactTwoPercentLossTriggersBackoff() {
        var controller = AdaptiveRateController(profile: .cloudflareTunnel)
        let initialBitrate = controller.currentBitrateBps
        let initialFPS = controller.currentFPS

        let decision = controller.evaluate(
            CongestionSnapshot(rttMs: 45, pendingMediaFrames: 0, packetLossRatio: 0.02)
        )

        #expect(decision.targetBitrateBps == Int(Double(initialBitrate) * 0.8))
        #expect(decision.targetFPS == initialFPS - 5)
        #expect(decision.frameAction == .send)
    }

    @Test("Window drop ratio helper computes exact ratio and handles zero samples")
    func windowDropRatioCalculation() {
        #expect(CongestionSnapshot.windowDropRatio(droppedDelta: 0, sentDelta: 0) == 0)
        #expect(CongestionSnapshot.windowDropRatio(droppedDelta: 1, sentDelta: 49) == 0.02)
        #expect(CongestionSnapshot.windowDropRatio(droppedDelta: 5, sentDelta: 0) == 1)
    }

    @Test("Unrecovered dependency gap requests forced keyframe when queue is drained")
    func unrecoveredGapRequestsKeyframeWhenDrained() {
        var controller = AdaptiveRateController(profile: .cloudflareTunnel)

        let decision = controller.evaluate(
            CongestionSnapshot(rttMs: nil, pendingMediaFrames: 0, packetLossRatio: nil, hasUnrecoveredGap: true)
        )

        #expect(decision.frameAction == .forceKeyframe)
    }
}
