import CoreProtocol
import Foundation
import NetworkAdapters

private func sleepHostClipboardPoll<C: Clock>(
    on clock: C,
    duration: Duration
) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension HostSessionController {
    var isClipboardSyncEnabled: Bool {
        productivity.clipboardSyncEnabled
    }

    var isClipboardPollingActive: Bool {
        productivity.clipboardPollTask != nil
    }

    func handleSetClipboardSync(_ enabled: Bool, sessionID: UUID, on host: HostSessionArbiter) {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        productivity.clipboardSessionID = sessionID
        productivity.clipboardSyncEnabled = enabled
        reconcileHostClipboardSync(sessionID: sessionID, on: host)
    }

    func handleClipboardPush(
        requestID: UUID,
        text: String,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        productivity.clipboardSessionID = sessionID
        let authority: FileWriteAuthority = (!isViewOnly && !isForcedViewOnly)
            ? .interactive(sessionID: sessionID)
            : .blocked
        let decision = productivity.clipboardPushGate.decide(requestID: requestID, authority: authority)
        if decision == .applied, let writtenChangeCount = hostPasteboard.writeString(text) {
            productivity.clipboardEchoGuard.recordHostWrite(changeCount: writtenChangeCount)
        }
        await sendControl(.clipboardPushResult(requestID: requestID, decision), sessionID: sessionID, on: host)
    }

    func reconcileHostClipboardSync(sessionID: UUID, on host: HostSessionArbiter) {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            stopClipboardPolling()
            return
        }
        guard productivity.clipboardSyncEnabled, productivity.clientActivity == .foreground else {
            stopClipboardPolling()
            productivity.clipboardEchoGuard.baseline(changeCount: hostPasteboard.changeCount)
            return
        }
        if productivity.clipboardPollTask != nil, productivity.clipboardSessionID == sessionID {
            return
        }
        stopClipboardPolling()
        productivity.clipboardSessionID = sessionID
        productivity.clipboardEchoGuard.baseline(changeCount: hostPasteboard.changeCount)
        productivity.clipboardPollEpoch &+= 1
        let expectedEpoch = productivity.clipboardPollEpoch
        let pollClock = clipboardClock
        let pollInterval = clipboardPollInterval
        productivity.clipboardPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleepHostClipboardPoll(on: pollClock, duration: pollInterval)
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.productivity.clipboardPollEpoch == expectedEpoch,
                      self.isHosting,
                      self.activeSessionID == sessionID,
                      self.activeSessionWelcomeSent
                else {
                    return
                }
                await self.pollHostClipboardOnce(sessionID: sessionID, expectedEpoch: expectedEpoch, on: host)
            }
        }
    }

    func stopHostClipboardSync(forSession sessionID: UUID?) {
        if let sessionID, let owner = productivity.clipboardSessionID, owner != sessionID {
            return
        }
        stopClipboardPolling()
        productivity.clipboardSessionID = nil
        productivity.clipboardSyncEnabled = false
        productivity.clipboardNextRevision = 1
        productivity.clipboardEchoGuard = HostClipboardEchoGuard()
        productivity.clipboardPushGate.reset()
    }

    private func pollHostClipboardOnce(sessionID: UUID, expectedEpoch: UInt64, on host: HostSessionArbiter) async {
        let changeCount = hostPasteboard.changeCount
        guard productivity.clipboardEchoGuard.shouldSend(
                  changeCount: changeCount,
                  syncEnabled: productivity.clipboardSyncEnabled,
                  activity: productivity.clientActivity
              ),
              let text = hostPasteboard.readString(),
              !text.isEmpty,
              text.utf8.count <= ControlMessage.maxClipboardBytes,
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              productivity.clipboardPollEpoch == expectedEpoch,
              productivity.clipboardSyncEnabled,
              productivity.clientActivity == .foreground
        else {
            return
        }
        let revision = productivity.clipboardNextRevision
        productivity.clipboardNextRevision = revision == UInt64.max ? 1 : revision + 1
        await sendControl(.clipboardFromHost(revision: revision, text: text), sessionID: sessionID, on: host)
    }

    private func stopClipboardPolling() {
        productivity.clipboardPollEpoch &+= 1
        productivity.clipboardPollTask?.cancel()
        productivity.clipboardPollTask = nil
    }
}
