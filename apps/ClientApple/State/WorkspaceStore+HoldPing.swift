import Foundation

struct HoldPingRuntime {
    var task: Task<Void, Never>?
    var lastAnswer: ContinuousClock.Instant?
    var firstWait = Duration.milliseconds(100)
    var interval = Duration.seconds(1)
    var silenceLimit = Duration.seconds(2)
}

extension WorkspaceStore {
    func keepHoldAlive() {
        guard holdPing.task == nil else {
            return
        }
        holdPing.lastAnswer = .now
        holdPing.task = Task { [weak self, wait = holdPing.firstWait] in
            try? await Task.sleep(for: wait)
            while let self, !Task.isCancelled, !dispatchedHeldButtons.isEmpty, connectionState.isConnected {
                guard isMacAnswering else {
                    await releaseHeldInputsWithoutPause()
                    break
                }
                await sendControlMessage(.ping(timestampMs: UInt64(max(0, Date().timeIntervalSince1970 * 1000))))
                try? await Task.sleep(for: holdPing.interval)
            }
            self?.holdPing.task = nil
        }
    }

    func macAnsweredPing() {
        holdPing.lastAnswer = .now
    }

    private var isMacAnswering: Bool {
        holdPing.lastAnswer.map { ContinuousClock.now - $0 <= holdPing.silenceLimit } ?? true
    }
}
