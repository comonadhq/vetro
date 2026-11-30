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
}
