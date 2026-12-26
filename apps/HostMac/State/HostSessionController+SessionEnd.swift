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
            await self.runSessionEndAction(after: ended, at: didSleep ? .waitWithASleepIsOver : .waitIsOver)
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

    func stopSessionEndAfterUnlock() async {
        guard !unlockCoordinator.isOpenedByPhone, let ended = power.unfinishedEnd else {
            return
        }
        cancelSessionEndTimer()
        await record(.macInUse, of: sharing.sessionEndAction, after: ended)
    }

    func lockBeforeSystemSleep() async {
        guard let ended = power.unfinishedEnd else {
            return
        }
        pauseSessionEndTimer()
        let action = Task { @MainActor in await runSessionEndAction(after: ended, at: .macWillSleep) }
        power.sessionEndTask = action
        await action.value
    }

    private func runSessionEndAction(after ended: EndedSession, at moment: SessionEndMoment) async {
        let action = sharing.sessionEndAction
        guard action != .nothing, isHosting, activeSessionID == nil else {
            return
        }
        let port = power.powerControlPort
        let skip = SessionEndRule.reasonToSkip(
            action,
            state: port.unlockSessionState(),
            quietFor: moment == .macWillSleep ? SessionEndRule.quietTime : port.timeSinceLocalInput()
        )
        let wasLocked = port.isScreenLocked()
        let result = if let skip { skip } else { await lockAfterSession(then: action, at: moment) }
        if !Task.isCancelled {
            power.sessionEndTask = nil
            if result == .sleepsLater || (result == .lockFailed && moment == .macWillSleep) {
                startSessionEndTimer()
            } else {
                cancelSessionEndTimer()
            }
        }
        if result == .sleepsLater, wasLocked {
            return
        }
        await record(result, of: action, after: ended)
    }

    private func record(_ result: SessionEndResult, of action: SessionEndAction, after ended: EndedSession) async {
        _ = await (result.changedTheMac ? care.auditWriter : care.requestAuditWriter).record(CareAuditAttempt(
            deviceName: ended.deviceName,
            peerKeyFingerprint: ended.peerKeyFingerprint,
            sessionID: ended.sessionID,
            requestID: UUID(),
            auditAction: action == .sleep ? .sessionEndSleep : .sessionEndLock,
            outcome: .sessionEnd(result)
        ))
    }

    private func lockAfterSession(
        then action: SessionEndAction,
        at moment: SessionEndMoment
    ) async -> SessionEndResult {
        let port = power.powerControlPort
        if !port.isScreenLocked() {
            guard port.lockScreen(), await waitForLockedScreen(while: { !Task.isCancelled }) else {
                return Task.isCancelled ? .stopped : .lockFailed
            }
        }
        guard action == .sleep else {
            return .done
        }
        guard moment == .waitIsOver else {
            return .sleepsLater
        }
        guard !Task.isCancelled, activeSessionID == nil else {
            return .stopped
        }
        return port.sleepSystem() ? .done : .sleepFailed
    }
}
