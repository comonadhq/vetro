import CoreProtocol
import Foundation
import NetworkAdapters

struct QuickSleepHold {
    var runningCount = 0
    var mayHaveSlept = false
    var isConfirmed = false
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

    var isConfirmedSleep: Bool {
        if case let .completed(result, _) = self { result.status == .done } else { false }
    }

    var isRefusalOfAnAwakeMac: Bool {
        switch self {
        case let .completed(result, _):
            switch result.status {
            case .done: false
            case .refusedNotReady: result.action == .lock
            case .refusedViewOnly, .failed: true
            }
        case let .authFailed(reason):
            reason == .hostRejectedClientKey
        case let .unreachable(reason):
            reason == .pairedDevicesUnreadable
        case .hostUnsupported, .protocolVersionMismatch:
            true
        case .cancelled, .replyUncertain, .peerDeniedByHost:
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

    func releaseReconnect(
        to host: PairedHostRecord,
        after outcome: ShortPowerActionOutcome,
        factBefore: MacFact?
    ) {
        guard var hold = quickSleepHolds.removeValue(forKey: host.publicKeyHex) else {
            return
        }
        hold.runningCount -= 1
        hold.mayHaveSlept = hold.mayHaveSlept || outcome.mayHaveSlept
        hold.isConfirmed = hold.isConfirmed || outcome.isConfirmedSleep
        if outcome.isRefusalOfAnAwakeMac, !hold.mayHaveSlept {
            noteRefusal(ofHost: host.publicKeyHex, factBefore: factBefore)
        }
        guard hold.runningCount == 0 else {
            quickSleepHolds[host.publicKeyHex] = hold
            return
        }
        if hold.mayHaveSlept {
            endReconnect(toSleepingHost: host.publicKeyHex, isConfirmed: hold.isConfirmed)
            return
        }
        if outcome.isRefusalOfAnAwakeMac {
            forgetSleep(ofHost: host.publicKeyHex)
        }
        if let target = failoverTargetHost, target.publicKeyHex == host.publicKeyHex,
           failoverTask == nil, failoverStatus.isReconnecting {
            beginAutomaticFailover(for: target)
        }
    }

    func noteRefusal(ofHost publicKeyHex: String, factBefore: MacFact?) {
        guard quickSleepHolds[publicKeyHex]?.mayHaveSlept != true,
              factBefore?.condition == .asleep,
              firstScreen.facts[publicKeyHex] == factBefore
        else {
            return
        }
        recordWidgetHostPowerState(forHostPublicKeyHex: publicKeyHex, powerState: .awake)
    }

    private func forgetSleep(ofHost publicKeyHex: String) {
        if activeConnectedHostPublicKeyHex == publicKeyHex,
           productivity.pendingSleepRequestID == nil,
           productivity.suppressAutoFailoverForSleepToken == activeSessionToken {
            productivity.suppressAutoFailoverForSleepToken = nil
        }
    }

    private func endReconnect(toSleepingHost publicKeyHex: String, isConfirmed: Bool) {
        forgetLeftOpenMac(publicKeyHex)
        if activeConnectedHostPublicKeyHex == publicKeyHex {
            productivity.suppressAutoFailoverForSleepToken = activeSessionToken
        }
        let isClosingItsSession = failoverTargetHost == nil
            && closingDroppedSession?.hostPublicKeyHex == publicKeyHex
        if failoverTargetHost?.publicKeyHex == publicKeyHex || isClosingItsSession {
            cancelFailover()
            if isConfirmed, let host = pairedHosts.first(where: { $0.publicKeyHex == publicKeyHex }) {
                showSessionEnd(.macSlept, of: host)
            } else {
                recordWidgetHostPowerState(forHostPublicKeyHex: publicKeyHex, powerState: .asleep)
            }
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
        productivity.isPowerActionDone = result.status == .done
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
