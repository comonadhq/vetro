import CoreProtocol
import Foundation
import NetworkAdapters

private func sleepResourceClock<C: Clock>(
    on clock: C,
    duration: Duration
) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension HostSessionController {
    func handleSetResourceWatch(enabled: Bool, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        guard enabled else {
            stopResourceWatch(for: sessionID)
            return
        }
        power.resourceWatchEpoch &+= 1
        let expectedEpoch = power.resourceWatchEpoch
        power.resourceWatchTask?.cancel()
        power.resourceWatchSessionID = sessionID
        await publishResourceSnapshot(expectedEpoch: expectedEpoch, sessionID: sessionID, on: host)
        guard power.resourceWatchEpoch == expectedEpoch,
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent
        else {
            return
        }
        let interval = power.services.resourceWatchInterval
        let clock = power.services.resourceClock
        power.resourceWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleepResourceClock(on: clock, duration: interval)
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.power.resourceWatchEpoch == expectedEpoch,
                      self.isHosting,
                      self.activeSessionID == sessionID,
                      self.activeSessionWelcomeSent
                else {
                    return
                }
                await self.publishResourceSnapshot(expectedEpoch: expectedEpoch, sessionID: sessionID, on: host)
            }
        }
    }

    func stopResourceWatch(for sessionID: UUID?) {
        if let sessionID, let owner = power.resourceWatchSessionID, owner != sessionID {
            return
        }
        power.resourceWatchEpoch &+= 1
        power.resourceWatchTask?.cancel()
        power.resourceWatchTask = nil
        power.resourceWatchSessionID = nil
    }

    private func publishResourceSnapshot(
        expectedEpoch: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard power.resourceWatchEpoch == expectedEpoch,
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let snapshot = power.resourceSampler.sampleSnapshot()
        else {
            return
        }
        await sendControl(.resourceSnapshot(snapshot), sessionID: sessionID, on: host)
    }
}
