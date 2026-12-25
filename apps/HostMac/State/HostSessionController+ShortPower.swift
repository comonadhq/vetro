import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization

extension HostSessionController {
    func handleShortPowerAction(_ request: ShortPowerActionRequest) async -> PowerActionResult {
        let status = switch request.action {
        case .lock:
            await runQuickLock(request)
        case .sleep:
            await runQuickSleep(request)
        }
        return PowerActionResult(requestID: request.requestID, action: request.action, status: status)
    }

    private func quickPowerRefusal() -> PowerActionStatus? {
        guard isHosting, sessionArbiter != nil else {
            return .refusedNotReady
        }
        guard !isViewOnly, !isForcedViewOnly else {
            return .refusedViewOnly
        }
        guard accessibilityChecker.isAccessibilityTrusted() else {
            Task.immediate { @MainActor in
                await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: true)
            }
            return .refusedViewOnly
        }
        return nil
    }

    private func runQuickLock(_ request: ShortPowerActionRequest) async -> PowerActionStatus {
        if let refusal = quickPowerRefusal() {
            return refusal
        }
        while let runningLock = power.quickLock {
            if let sharedStatus = await runningLock.value {
                return sharedStatus
            }
        }
        let lock = Task { await lockForQuickAction(request) }
        power.quickLock = lock
        let status = await lock.value ?? .refusedNotReady
        if status == .done {
            await settleAfterQuickLock()
        }
        return status
    }

    private func lockForQuickAction(_ request: ShortPowerActionRequest) async -> PowerActionStatus? {
        let caller = HostPowerCaller.quickAction(UUID())
        power.callGate.arm(caller)
        defer {
            power.callGate.disarm(caller)
            power.quickLock = nil
        }
        if let refusal = quickPowerRefusal() {
            return refusal
        }
        await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        let port = power.powerControlPort
        let outcome = await request.performIfAuthorized(gatedPowerCall(for: caller) { port.lockScreen() })
        switch outcome {
        case .callerUnavailable:
            return nil
        case .inputDisabled, .hostDisarmed:
            return quickPowerRefusal() ?? .refusedViewOnly
        case .rejected:
            return .failed
        case .accepted:
            let locked = await awaitScreenLockedForShortPower()
            guard isHosting else {
                return .refusedNotReady
            }
            return locked ? .done : .failed
        }
    }

    private func settleAfterQuickLock() async {
        await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
        guard isHosting, let activeSessionID else {
            return
        }
        releaseSessionDisplayHold(for: activeSessionID)
        Task { await broadcastCurrentHostLockState() }
    }

    private func runQuickSleep(_ request: ShortPowerActionRequest) async -> PowerActionStatus {
        let caller = HostPowerCaller.quickAction(UUID())
        power.callGate.arm(caller)
        defer { power.callGate.disarm(caller) }
        if let refusal = quickPowerRefusal() {
            return refusal
        }
        guard !power.isAnySleepInFlight else {
            return .refusedNotReady
        }
        guard power.powerControlPort.canSleepSystem() else {
            return .failed
        }
        power.isQuickSleepInFlight = true
        defer { power.isQuickSleepInFlight = false }

        let port = power.powerControlPort
        let holds = sessionHold
        let releasedHolds = Mutex<[UUID: HostReleasedHold]>([:])
        let outcome = await request.performIfAuthorized(gatedPowerCall(for: caller) {
            releasedHolds.withLock { $0 = holds.releaseAllSessions() }
            return port.sleepSystem()
        })
        switch outcome {
        case .callerUnavailable:
            return .refusedNotReady
        case .inputDisabled, .hostDisarmed:
            return quickPowerRefusal() ?? .refusedViewOnly
        case .rejected:
            restoreHolds(releasedHolds.withLock { $0 })
            return .failed
        case .accepted:
            endActiveSessionForShortSleep()
            return .done
        }
    }

    private func restoreHolds(_ released: [UUID: HostReleasedHold]) {
        guard let activeSessionID, let hold = released[activeSessionID] else {
            return
        }
        acquireSessionHold(for: activeSessionID, includeSystem: hold.system, includeDisplay: hold.display)
    }

    private func endActiveSessionForShortSleep() {
        guard let sessionID = activeSessionID, let arbiter = sessionArbiter else {
            return
        }
        stopResourceWatch(for: sessionID)
        stopTunnelCongestionSampler()
        Task {
            await arbiter.endActiveSession(sessionID: sessionID, reason: .hostSleeping)
            if activeSessionID == sessionID {
                let revokedGrant = clearActiveSessionState()
                await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
            }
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
