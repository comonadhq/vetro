import CoreProtocol
import Foundation

enum DeckMoreMacAction: Equatable, Hashable, Sendable {
    case macResources
    case lockMac
    case sleepMac

    static func visibleActions(canControlPower: Bool) -> [Self] {
        if canControlPower {
            [.macResources, .lockMac, .sleepMac]
        } else {
            [.macResources]
        }
    }
}

extension WorkspaceStore {
    var canControlHostPower: Bool {
        connectionState.isConnected && isEffectiveInputEnabled
    }

    var isSleepConfirmationPresented: Bool {
        get { productivity.isSleepConfirmationPresented }
        set { productivity.isSleepConfirmationPresented = newValue }
    }

    var lastPowerActionNotice: String? {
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
        case (.sleep, .done):
            productivity.suppressAutoFailoverForSleepToken = token
            cancelFailover()
            productivity.lastPowerActionNotice = "Mac is going to sleep."
        case (_, .refusedViewOnly):
            productivity.lastPowerActionNotice = "Power actions require full control."
        case (_, .refusedNotReady):
            productivity.lastPowerActionNotice = "This Mac is not ready for that power action."
        case (.lock, .failed):
            productivity.lastPowerActionNotice = "Could not lock this Mac."
        case (.sleep, .failed):
            productivity.lastPowerActionNotice = "Could not put this Mac to sleep."
        }
    }
}
