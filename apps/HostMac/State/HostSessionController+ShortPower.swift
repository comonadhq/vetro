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
        let status = await lockOnce(for: request)
        if status == .done {
            await settleAfterQuickLock()
        }
        return status
    }

    private func lockOnce(for request: ShortPowerActionRequest) async -> PowerActionStatus {
        while let runningLock = power.quickLock {
            if let sharedStatus = await runningLock.value {
                return sharedStatus
            }
        }
        let lock = Task { await lockForQuickAction(request) }
        power.quickLock = lock
        return await lock.value ?? .refusedNotReady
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
            let locked = await waitForLockedScreen { isHosting }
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
        if let refusal = power.sleepRefusal {
            return refusal
        }
        power.isQuickSleepInFlight = true
        defer { power.isQuickSleepInFlight = false }
        if !power.isLocked {
            let lock = await lockOnce(for: request)
            guard lock == .done else {
                return lock
            }
        }

        let port = power.powerControlPort
        let holds = sessionHold
        let releasedHolds = Mutex<[UUID: HostReleasedHold]>([:])
        let outcome = await request.performIfAuthorized(gatedPowerCall(for: caller) {
            releasedHolds.withLock { $0 = holds.releaseAllSessions() }
            return port.sleepLockedSystem()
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
            Task.immediate { @MainActor in
                await endActiveSessionForSleep(until: .now + SystemSleepObserver.messageLimit)
            }
            return .done
        }
    }

    private func restoreHolds(_ released: [UUID: HostReleasedHold]) {
        guard let activeSessionID, let hold = released[activeSessionID] else {
            return
        }
        acquireSessionHold(for: activeSessionID, includeSystem: hold.system, includeDisplay: hold.display)
    }
}
