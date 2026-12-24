import Foundation

extension HostSessionController {
    var endedSession: EndedSession? {
        guard isHosting, activeSessionWelcomeSent, let activeSessionID else {
            return nil
        }
        return EndedSession(
            sessionID: activeSessionID,
            deviceName: activePeerName ?? "unknown",
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: activePeerPublicKey)
        )
    }

    func setSessionEndAction(_ action: SessionEndAction) {
        sharing.sessionEndAction = action
        sharing.settings.setSessionEndAction(action)
        if action == .nothing {
            cancelSessionEndTimer()
        }
    }

    func keepSessionEnd() {
        guard sharing.sessionEndAction != .nothing, let endedSession else {
            return
        }
        power.unfinishedEnd = endedSession
    }

    func startSessionEndTimer() {
        guard let ended = power.unfinishedEnd else {
            return
        }
        power.sessionEndTask?.cancel()
        power.sessionEndHold.acquire(for: ended.sessionID, includeDisplay: false)
        let services = power.services
        let asleepBefore = services.timeAsleep()
        power.sessionEndTask = Task { @MainActor [weak self] in
            try? await sleepPowerClock(on: services.powerClock, duration: services.sessionEndDelay)
            guard let self, !Task.isCancelled else {
                return
            }
            let didSleep = services.timeAsleep() - asleepBefore > .seconds(1)
            await self.runSessionEndAction(after: ended, didSleepInTheWait: didSleep)
        }
    }

    func pauseSessionEndTimer() {
        power.sessionEndTask?.cancel()
        power.sessionEndTask = nil
        power.sessionEndHold.releaseAllSessions()
    }

    func cancelSessionEndTimer() {
        pauseSessionEndTimer()
        power.unfinishedEnd = nil
    }

    private func runSessionEndAction(after ended: EndedSession, didSleepInTheWait: Bool) async {
        let action = sharing.sessionEndAction
        guard action != .nothing, isHosting, activeSessionID == nil else {
            return
        }
        let port = power.powerControlPort
        let skip = SessionEndRule.reasonToSkip(
            action,
            state: port.unlockSessionState(),
            quietFor: port.timeSinceLocalInput()
        )
        let wasLocked = port.isScreenLocked()
        let result = if let skip { skip } else { await lockAfterSession(then: action, mayStayAwake: didSleepInTheWait) }
        if !Task.isCancelled {
            power.sessionEndTask = nil
            if result == .sleepsLater {
                startSessionEndTimer()
            } else {
                cancelSessionEndTimer()
            }
        }
        if result == .sleepsLater, wasLocked {
            return
        }
        _ = await care.auditWriter.record(CareAuditAttempt(
            deviceName: ended.deviceName,
            peerKeyFingerprint: ended.peerKeyFingerprint,
            sessionID: ended.sessionID,
            requestID: UUID(),
            auditAction: action == .sleep ? .sessionEndSleep : .sessionEndLock,
            outcome: .sessionEnd(result)
        ))
    }

    private func lockAfterSession(then action: SessionEndAction, mayStayAwake: Bool) async -> SessionEndResult {
        let port = power.powerControlPort
        if !port.isScreenLocked() {
            guard port.lockScreen(), await isLockedAfterSession() else {
                return Task.isCancelled ? .stopped : .lockFailed
            }
        }
        guard action == .sleep else {
            return .done
        }
        if mayStayAwake {
            return .sleepsLater
        }
        guard !Task.isCancelled, activeSessionID == nil else {
            return .stopped
        }
        return port.sleepSystem() ? .done : .sleepFailed
    }

    private func isLockedAfterSession() async -> Bool {
        let services = power.services
        for _ in 0 ..< max(1, services.lockPollAttempts) {
            if power.powerControlPort.isScreenLocked() {
                return true
            }
            try? await sleepPowerClock(on: services.powerClock, duration: services.lockPollInterval)
            if Task.isCancelled {
                break
            }
        }
        return power.powerControlPort.isScreenLocked()
    }
}
