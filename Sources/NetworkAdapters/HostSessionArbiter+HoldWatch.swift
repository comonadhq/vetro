import Foundation

struct HoldWatch {
    var lastHeard: ContinuousClock.Instant
    let task: Task<Void, Never>
}

extension HostSessionArbiter {
    func watchHold(_ isHolding: Bool, sessionID: UUID) {
        guard isHolding else {
            holdWatches.removeValue(forKey: sessionID)?.task.cancel()
            return
        }
        guard holdWatches[sessionID] == nil else {
            return
        }
        let (limit, clock) = (silenceLimit, waitClock)
        let task = Task { [weak self] in
            var rest: Duration? = limit
            while let time = rest, await (try? clock.sleepUntil(clock.now() + time)) != nil {
                rest = await self?.checkSilence(of: sessionID)
            }
        }
        holdWatches[sessionID] = HoldWatch(lastHeard: clock.now(), task: task)
    }

    private func checkSilence(of sessionID: UUID) async -> Duration? {
        guard let watch = holdWatches[sessionID] else {
            return nil
        }
        let left = silenceLimit - (waitClock.now() - watch.lastHeard)
        guard left <= .zero else {
            return left
        }
        await sessionEventHandler?(.phoneWentSilent(sessionID: sessionID))
        return silenceLimit
    }
}
