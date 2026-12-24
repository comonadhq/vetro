import CoreProtocol
import Foundation
import NetworkAdapters

struct QuickSleepHold {
    var runningCount = 0
    var mayHaveSlept = false
}

extension ShortPowerActionOutcome {
    var mayHaveSlept: Bool {
        switch self {
        case let .completed(result, _):
            result.status == .done
        case .replyUncertain:
            true
        case .cancelled, .authFailed, .hostUnsupported, .protocolVersionMismatch, .peerDeniedByHost, .unreachable:
            false
        }
    }

    var isRefusalOfTheMac: Bool {
        if case let .completed(result, _) = self {
            result.status != .done
        } else {
            false
        }
    }
}

extension WorkspaceStore {
    func holdReconnect(to host: PairedHostRecord) {
        quickSleepHolds[host.publicKeyHex, default: QuickSleepHold()].runningCount += 1
        guard failoverTargetHost?.publicKeyHex == host.publicKeyHex, failoverTask != nil else {
            return
        }
        failoverGeneration &+= 1
        failoverTask?.cancel()
        failoverTask = nil
    }

    func releaseReconnect(to host: PairedHostRecord, after outcome: ShortPowerActionOutcome) {
        guard var hold = quickSleepHolds.removeValue(forKey: host.publicKeyHex) else {
            return
        }
        hold.runningCount -= 1
        hold.mayHaveSlept = hold.mayHaveSlept || outcome.mayHaveSlept
        guard hold.runningCount == 0 else {
            quickSleepHolds[host.publicKeyHex] = hold
            return
        }
        if hold.mayHaveSlept {
            endReconnect(toSleepingHost: host.publicKeyHex)
            return
        }
        if outcome.isRefusalOfTheMac {
            forgetSleep(ofHost: host.publicKeyHex)
        }
        if let target = failoverTargetHost, target.publicKeyHex == host.publicKeyHex,
           failoverTask == nil, failoverStatus.isReconnecting {
            beginAutomaticFailover(for: target, reason: lastErrorMessage)
        }
    }

    private func forgetSleep(ofHost publicKeyHex: String) {
        if activeConnectedHostPublicKeyHex == publicKeyHex,
           productivity.pendingSleepRequestID == nil,
           productivity.suppressAutoFailoverForSleepToken == activeSessionToken {
            productivity.suppressAutoFailoverForSleepToken = nil
        }
    }

    private func endReconnect(toSleepingHost publicKeyHex: String) {
        if activeConnectedHostPublicKeyHex == publicKeyHex {
            productivity.suppressAutoFailoverForSleepToken = activeSessionToken
        }
        let isClosingItsSession = failoverTargetHost == nil
            && closingDroppedSession?.hostPublicKeyHex == publicKeyHex
        if failoverTargetHost?.publicKeyHex == publicKeyHex || isClosingItsSession {
            cancelFailover()
            recordWidgetHostPowerState(forHostPublicKeyHex: publicKeyHex, powerState: .asleep)
        }
    }

    func cancelPowerActions(forHostPublicKeyHex publicKeyHex: String) {
        let hostID = WidgetHostSnapshot.stableHostID(forPublicKeyHex: publicKeyHex)
        if pendingControlCenterPowerRequest?.hostID == hostID {
            pendingControlCenterPowerRequest = nil
        }
        for (taskID, entry) in activePowerActionTasks where entry.hostID == hostID {
            activePowerActionTasks.removeValue(forKey: taskID)
            entry.task.cancel()
        }
    }

    var canControlHostPower: Bool {
        connectionState.isConnected && isEffectiveInputEnabled
    }

    var isSleepConfirmationPresented: Bool {
        get { productivity.isSleepConfirmationPresented }
        set { productivity.isSleepConfirmationPresented = newValue }
    }

    var lastPowerActionNotice: LocalizedStringResource? {
        productivity.lastPowerActionNotice
    }

    func presentSleepConfirmation() {
        guard canControlHostPower else {
            return
        }
        productivity.isSleepConfirmationPresented = true
    }

    func dismissSleepConfirmation() {
        productivity.isSleepConfirmationPresented = false
    }

    func clearPowerActionNotice() {
        productivity.lastPowerActionNotice = nil
    }

    @discardableResult
    func requestLockMac() async -> UUID? {
        guard canControlHostPower else {
            return nil
        }
        let requestID = UUID()
        productivity.pendingPowerActionRequestID = requestID
        productivity.lastPowerActionNotice = nil
        await sendControlMessage(.lockMac(requestID: requestID))
        return requestID
    }

    @discardableResult
    func requestSleepMac() async -> UUID? {
        productivity.isSleepConfirmationPresented = false
        guard canControlHostPower else {
            return nil
        }
        let requestID = UUID()
        productivity.pendingPowerActionRequestID = requestID
        productivity.pendingSleepRequestID = requestID
        productivity.suppressAutoFailoverForSleepToken = activeSessionToken
        productivity.lastPowerActionNotice = nil
        cancelFailover()
        await sendControlMessage(.sleepMac(requestID: requestID))
        return requestID
    }

    func handleIncomingPowerActionResult(_ result: PowerActionResult, token: UUID) {
        if productivity.pendingPowerActionRequestID == result.requestID {
            productivity.pendingPowerActionRequestID = nil
        }
        if result.action == .sleep, productivity.pendingSleepRequestID == result.requestID {
            productivity.pendingSleepRequestID = nil
            if result.status != .done, productivity.suppressAutoFailoverForSleepToken == token {
                productivity.suppressAutoFailoverForSleepToken = nil
            }
        }
        switch (result.action, result.status) {
        case (.lock, .done):
            productivity.lastPowerActionNotice = "Mac locked."
            if let activeHex = activeConnectedHostPublicKeyHex {
                recordWidgetHostPowerState(forHostPublicKeyHex: activeHex, powerState: .locked)
            }
        case (.sleep, .done):
            productivity.suppressAutoFailoverForSleepToken = token
            cancelFailover()
            productivity.lastPowerActionNotice = "Mac is going to sleep."
            if let activeHex = activeConnectedHostPublicKeyHex {
                recordWidgetHostPowerState(forHostPublicKeyHex: activeHex, powerState: .asleep)
            }
        case (_, .refusedViewOnly):
            productivity.lastPowerActionNotice = ControlRefusal.text
        case (_, .refusedNotReady):
            productivity.lastPowerActionNotice = "The Mac is not ready for this. Wait a moment, then try again."
        case (.lock, .failed):
            productivity.lastPowerActionNotice = "The Mac did not lock. Try again."
        case (.sleep, .failed):
            productivity.lastPowerActionNotice = "The Mac did not go to sleep. Try again."
        }
    }
}
