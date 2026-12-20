import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func handleShortPowerAction(_ request: ShortPowerActionRequest) async -> PowerActionResult {
        if let refused = await checkShortPowerPreconditions(request) {
            return refused
        }
        switch request.action {
        case .lock:
            return await executeShortLock(request)
        case .sleep:
            return await executeShortSleep(request)
        }
    }

    private func checkShortPowerPreconditions(_ request: ShortPowerActionRequest) async -> PowerActionResult? {
        if let syncRefusal = synchronousShortPowerRefusal(for: request) {
            if syncRefusal.status == .refusedViewOnly, !accessibilityChecker.isAccessibilityTrusted() {
                _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
            }
            return syncRefusal
        }
        guard await request.isStillAuthorized() else {
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedNotReady)
        }
        if let postAwaitRefusal = synchronousShortPowerRefusal(for: request) {
            if postAwaitRefusal.status == .refusedViewOnly, !accessibilityChecker.isAccessibilityTrusted() {
                _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
            }
            return postAwaitRefusal
        }
        return nil
    }

    private func synchronousShortPowerRefusal(for request: ShortPowerActionRequest) -> PowerActionResult? {
        guard isHosting, sessionArbiter != nil else {
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedNotReady)
        }
        guard !isViewOnly, !isForcedViewOnly, accessibilityChecker.isAccessibilityTrusted() else {
            return PowerActionResult(requestID: request.requestID, action: request.action, status: .refusedViewOnly)
        }
        return nil
    }

    private func executeShortLock(_ request: ShortPowerActionRequest) async -> PowerActionResult {
        await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        if let refused = await checkShortPowerPreconditions(request) {
            return refused
        }
        guard power.powerControlPort.lockScreen() else {
            return PowerActionResult(requestID: request.requestID, action: .lock, status: .failed)
        }
        let locked = await awaitScreenLockedForShortPower()
        guard isHosting else {
            return PowerActionResult(requestID: request.requestID, action: .lock, status: .refusedNotReady)
        }
        if locked {
            await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
            guard isHosting else {
                return PowerActionResult(requestID: request.requestID, action: .lock, status: .refusedNotReady)
            }
            if let activeSessionID {
                releaseSessionDisplayHold(for: activeSessionID)
                await broadcastCurrentHostLockState()
            }
            return PowerActionResult(requestID: request.requestID, action: .lock, status: .done)
        }
        return PowerActionResult(requestID: request.requestID, action: .lock, status: .failed)
    }

    private func executeShortSleep(_ request: ShortPowerActionRequest) async -> PowerActionResult {
        guard !power.isAnySleepInFlight else {
            return PowerActionResult(requestID: request.requestID, action: .sleep, status: .refusedNotReady)
        }
        guard power.powerControlPort.canSleepSystem() else {
            return PowerActionResult(requestID: request.requestID, action: .sleep, status: .failed)
        }
        let sleepOwnerID = UUID()
        power.shortPowerSleepOwnerID = sleepOwnerID
        defer {
            if power.shortPowerSleepOwnerID == sleepOwnerID {
                power.shortPowerSleepOwnerID = nil
            }
        }

        let priorSessionID = activeSessionID
        let priorHolds = (
            system: priorSessionID.map { sessionHold.hasSystemHold(for: $0) } ?? false,
            display: priorSessionID.map { sessionHold.hasDisplayHold(for: $0) } ?? false
        )
        sessionHold.releaseAllSessions()

        if let refusal = await checkShortPowerPreconditions(request) {
            restoreShortSleepHolds(sessionID: priorSessionID, priorHolds: priorHolds)
            return refusal
        }
        guard power.powerControlPort.sleepSystem() else {
            restoreShortSleepHolds(sessionID: priorSessionID, priorHolds: priorHolds)
            return PowerActionResult(requestID: request.requestID, action: .sleep, status: .failed)
        }
        await endActiveSessionForShortSleep()
        return PowerActionResult(requestID: request.requestID, action: .sleep, status: .done)
    }

    private func restoreShortSleepHolds(
        sessionID: UUID?,
        priorHolds: (system: Bool, display: Bool)
    ) {
        guard let sessionID,
              isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              priorHolds.system || priorHolds.display
        else {
            return
        }
        acquireSessionHold(for: sessionID, includeSystem: priorHolds.system, includeDisplay: priorHolds.display)
    }

    private func endActiveSessionForShortSleep() async {
        guard let sessionID = activeSessionID, let arbiter = sessionArbiter else {
            return
        }
        stopResourceWatch(for: sessionID)
        stopTunnelCongestionSampler()
        await arbiter.endActiveSession(sessionID: sessionID, reason: .hostSleeping)
        if activeSessionID == sessionID {
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
    }

    private func awaitScreenLockedForShortPower() async -> Bool {
        if power.powerControlPort.isScreenLocked() {
            return true
        }
        let maxAttempts = max(1, power.services.lockPollAttempts)
        for _ in 0 ..< maxAttempts {
            guard isHosting else {
                return false
            }
            try? await sleepPowerClock(on: power.services.powerClock, duration: power.services.lockPollInterval)
            if power.powerControlPort.isScreenLocked() {
                return true
            }
        }
        return false
    }
}
