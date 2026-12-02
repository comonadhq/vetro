import CapturePipeline
import Foundation
import NetworkAdapters
import RateControl

extension HostSessionController {
    func startTunnelCongestionSamplerIfNeeded(for sessionID: UUID, transportKind: PeerTransportKind) {
        stopTunnelCongestionSampler()
        guard transportKind.isCloudflareTunnel, let arbiter = sessionArbiter else {
            return
        }
        let interval = tunnelCongestionSampleInterval
        tunnelCongestionTask = Task { @MainActor [weak self] in
            var previousDropped: UInt64 = 0
            var previousSent: UInt64 = 0
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self, self.activeSessionID == sessionID else {
                    return
                }
                guard let sample = await arbiter.tunnelCongestion(forSession: sessionID) else {
                    continue
                }
                guard self.activeSessionID == sessionID else {
                    return
                }
                let droppedDelta = sample.droppedMediaFrames >= previousDropped
                    ? sample.droppedMediaFrames - previousDropped
                    : sample.droppedMediaFrames
                let sentDelta = sample.sentMediaFrames >= previousSent
                    ? sample.sentMediaFrames - previousSent
                    : sample.sentMediaFrames
                previousDropped = sample.droppedMediaFrames
                previousSent = sample.sentMediaFrames

                guard let snapshot = Self.makeCongestionSnapshot(
                    sample: sample,
                    droppedDelta: droppedDelta,
                    sentDelta: sentDelta
                ) else {
                    continue
                }
                _ = await self.captureCoordinator.reportCongestion(snapshot, ownerID: sessionID)
            }
        }
    }

    func stopTunnelCongestionSampler() {
        tunnelCongestionTask?.cancel()
        tunnelCongestionTask = nil
    }

    static func makeCongestionSnapshot(
        sample: TunnelCongestionSample,
        droppedDelta: UInt64,
        sentDelta: UInt64
    ) -> CongestionSnapshot? {
        let hasMediaActivity = droppedDelta > 0 || sentDelta > 0
        let hasUnrecoveredGap = sample.videoRecovery == .needsKeyframe
        let rttMs = sample.controlRTT.map(Self.durationMilliseconds)
        guard rttMs != nil || hasMediaActivity || sample.pendingMediaFrames > 0 || hasUnrecoveredGap else {
            return nil
        }
        let lossRatio: Double? = hasMediaActivity
            ? CongestionSnapshot.windowDropRatio(droppedDelta: droppedDelta, sentDelta: sentDelta)
            : nil
        return CongestionSnapshot(
            rttMs: rttMs,
            pendingMediaFrames: sample.pendingMediaFrames,
            packetLossRatio: lossRatio,
            hasUnrecoveredGap: hasUnrecoveredGap
        )
    }

    private static func durationMilliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000.0 + Double(attoseconds) / 1_000_000_000_000_000.0
    }
}
