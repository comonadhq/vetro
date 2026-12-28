import CoreProtocol
import Foundation
import NetworkAdapters

struct HoldSign {
    var task: Task<Void, Never>?
    var isTold = false
    var unansweredPings = 0
    var firstPingAfterOwnEnd: UInt64?
    var interval = Duration.milliseconds(500)

    static let unansweredPingLimit = 4

    static var pingTime: UInt64 {
        UInt64(ProcessInfo.processInfo.systemUptime * 1000)
    }
}

extension WorkspaceStore {
    private var holdSign: HoldSign {
        get { productivity.deviceTouches.holdSign }
        set { productivity.deviceTouches.holdSign = newValue }
    }

    var holdsInputOnTheMac: Bool {
        let touches = productivity.deviceTouches
        return !dispatchedHeldScancodes.isEmpty || !dispatchedHeldButtons.isEmpty || touches.hasFingersOnTheMac
            || touches.pencil.onTheMac != .away || !touches.gamepad.buttonsOnTheMac.isEmpty
            || touches.gamepad.direct.isHeld
    }

    func signHold(over transport: any ClientTransportSession) async {
        guard holdsInputOnTheMac else {
            return
        }
        repeatHoldSign()
        guard !holdSign.isTold, negotiatedProtocolFeatures?.contains(.gamepad) == true,
              let payload = try? ControlMessage.device(.holding(true)).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        holdSign.isTold = true
        try? await transport.sendFrame(frame)
    }

    private func repeatHoldSign() {
        guard holdSign.task == nil else {
            return
        }
        holdSign.unansweredPings = 0
        holdSign.task = Task { [weak self, interval = holdSign.interval] in
            while await (try? Task.sleep(for: interval)) != nil, let self, await sendNextHoldSign() {}
            if !Task.isCancelled {
                self?.holdSign.task = nil
            }
        }
    }

    private func sendNextHoldSign() async -> Bool {
        if holdsInputOnTheMac {
            endHoldOfASilentMac()
            holdSign.unansweredPings += 1
            Task { await sendControlMessage(.ping(timestampMs: HoldSign.pingTime)) }
            return true
        }
        if holdSign.isTold {
            await sendControlMessage(.device(.holding(false)), while: { [weak self] in self?.endHold() == true })
        }
        return holdSign.isTold
    }

    private func endHold() -> Bool {
        holdSign.isTold = holdsInputOnTheMac
        return !holdsInputOnTheMac
    }

    private func endHoldOfASilentMac() {
        guard holdSign.unansweredPings == HoldSign.unansweredPingLimit else {
            return
        }
        holdSign.unansweredPings = 0
        holdSign.firstPingAfterOwnEnd = HoldSign.pingTime
        Task { await releaseHeldInputsWithoutPause() }
    }

    func endHoldBeforeACommand() async {
        holdSign.firstPingAfterOwnEnd = HoldSign.pingTime
        if holdsInputOnTheMac {
            await releaseHeldInputsWithoutPause()
        }
    }

    func macAnswered(pingTime: UInt64) {
        holdSign.unansweredPings = 0
        if let first = holdSign.firstPingAfterOwnEnd, pingTime >= first {
            holdSign.firstPingAfterOwnEnd = nil
        }
    }

    func macLetGo() {
        if holdSign.firstPingAfterOwnEnd == nil {
            Task { await releaseHeldInputsWithoutPause() }
        }
    }

    func forgetHeldInputs() {
        _ = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        _ = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        _ = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        _ = cancelDeviceTouches()
        _ = physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState)
        dispatchedHeldScancodes.removeAll()
        dispatchedHeldButtons.removeAll()
        productivity.deviceTouches.hasFingersOnTheMac = false
        productivity.deviceTouches.pencil.onTheMac = .away
        productivity.deviceTouches.gamepad.buttonsOnTheMac = []
        productivity.deviceTouches.gamepad.direct.isHeld = false
    }

    func endHoldSign() {
        holdSign.task?.cancel()
        holdSign = HoldSign()
    }
}
