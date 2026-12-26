import CoreProtocol
import Foundation

struct ClientFieldLeave {
    static let longestWait = Duration.seconds(5)

    private var number: UInt32 = 0
    private(set) var waitingFor: UInt32?
    private(set) var endedNumber: UInt32 = 0
    private(set) var isStillOpen = false
    private(set) var hasLeft = false
    var rest = TapRest()

    mutating func start() -> UInt32 {
        number &+= 1
        (waitingFor, hasLeft) = (number, false)
        return number
    }

    mutating func end(_ ended: UInt32, _ result: LeaveFieldResult) -> Bool {
        guard waitingFor == ended else {
            return false
        }
        (waitingFor, endedNumber) = (nil, ended)
        (isStillOpen, hasLeft) = (result == .stillOpen, result == .left)
        return true
    }

    mutating func blockChanged(to reason: InputBlockReason?) {
        isStillOpen = isStillOpen && reason == .passwordField
        hasLeft = hasLeft && reason == nil
    }

    mutating func forgetTheEnd() {
        hasLeft = false
    }

    mutating func endSession() {
        (waitingFor, isStillOpen, hasLeft) = (nil, false, false)
    }
}

extension WorkspaceStore {
    var canLeaveField: Bool {
        inputBlockReason == .passwordField && screenState.macPrompt == nil && isEffectiveInputEnabled
            && negotiatedProtocolFeatures?.contains(.leaveField) == true
    }

    var isLeavingField: Bool {
        screenState.fieldLeave.waitingFor != nil
    }

    func leaveField() async {
        guard canLeaveField, !isLeavingField, screenState.fieldLeave.rest.isOver() else {
            return
        }
        let number = screenState.fieldLeave.start()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: ClientFieldLeave.longestWait)
            self?.endFieldLeave(number, .stillOpen)
        }
        await sendControlMessage(.leaveField(.leave(number: number)))
    }

    func handleIncomingLeaveField(_ message: LeaveFieldMessage) {
        if case let .ended(number, result) = message {
            endFieldLeave(number, result)
        }
    }

    private func endFieldLeave(_ number: UInt32, _ result: LeaveFieldResult) {
        guard screenState.fieldLeave.end(number, result) else {
            return
        }
        screenState.fieldLeave.blockChanged(to: inputBlockReason)
        if screenState.fieldLeave.isStillOpen {
            showInputBlockNotice()
        }
    }
}
