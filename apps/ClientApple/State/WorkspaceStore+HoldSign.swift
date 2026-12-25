import CoreProtocol
import NetworkAdapters

struct HoldSign {
    static let interval = Duration.milliseconds(500)

    var task: Task<Void, Never>?
    var isTold = false
}

extension WorkspaceStore {
    var holdsInputOnTheMac: Bool {
        let touches = productivity.deviceTouches
        return !dispatchedHeldScancodes.isEmpty || !dispatchedHeldButtons.isEmpty || touches.hasFingersOnTheMac
            || touches.pencil.onTheMac != .away || !touches.gamepad.buttonsOnTheMac.isEmpty
    }

    func signHold(over transport: any ClientTransportSession) async {
        guard holdsInputOnTheMac, !productivity.deviceTouches.holdSign.isTold,
              negotiatedProtocolFeatures?.contains(.gamepad) == true,
              let payload = try? ControlMessage.device(.holding(true)).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        productivity.deviceTouches.holdSign.isTold = true
        repeatHoldSign()
        try? await transport.sendFrame(frame)
    }

    private func repeatHoldSign() {
        guard productivity.deviceTouches.holdSign.task == nil else {
            return
        }
        productivity.deviceTouches.holdSign.task = Task { [weak self] in
            while await (try? Task.sleep(for: HoldSign.interval)) != nil, let self, await sendNextHoldSign() {}
            if !Task.isCancelled {
                self?.productivity.deviceTouches.holdSign.task = nil
            }
        }
    }

    private func sendNextHoldSign() async -> Bool {
        if holdsInputOnTheMac {
            await sendControlMessage(.device(.holding(true)))
        } else {
            await sendControlMessage(.device(.holding(false)), while: { [weak self] in self?.endHold() == true })
        }
        return productivity.deviceTouches.holdSign.isTold
    }

    private func endHold() -> Bool {
        productivity.deviceTouches.holdSign.isTold = holdsInputOnTheMac
        return !holdsInputOnTheMac
    }

    func forgetHeldInputs() {
        dispatchedHeldScancodes.removeAll()
        dispatchedHeldButtons.removeAll()
        productivity.deviceTouches.hasFingersOnTheMac = false
        productivity.deviceTouches.pencil.onTheMac = .away
        productivity.deviceTouches.gamepad.buttonsOnTheMac = []
    }

    func endHoldSign() {
        productivity.deviceTouches.holdSign.task?.cancel()
        productivity.deviceTouches.holdSign = HoldSign()
    }
}
