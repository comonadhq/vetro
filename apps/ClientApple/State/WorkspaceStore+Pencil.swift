import CoreProtocol
import Foundation
import QuartzCore

struct PencilTouches {
    static let restSeconds: TimeInterval = 0.5

    var engine = PencilStrokeEngine()
    var leaving: Task<Void, Never>?
    var lastUse: TimeInterval = -.infinity
    var onTheMac = PencilStrokeEngine.Mode.away
}

enum PencilPreference {
    private static let key = "uk.co.comonad.vetro.client.drawWithPencil"

    static func load(from defaults: UserDefaults?) -> Bool {
        defaults?.bool(forKey: key) ?? false
    }

    static func save(_ isOn: Bool, to defaults: UserDefaults?) {
        defaults?.set(isOn, forKey: key)
    }
}

extension WorkspaceStore {
    var isPencilKnown: Bool {
        negotiatedProtocolFeatures?.contains(.pencil) == true
    }

    var wantsPencil: Bool {
        productivity.devices.wantsPencil
    }

    var drawsWithPencil: Bool {
        wantsPencil && isPencilKnown && connectionState.isConnected && isEffectiveInputEnabled
    }

    var isPencilInUse: Bool {
        let pencil = productivity.deviceTouches.pencil
        return drawsWithPencil && (pencil.engine.mode != .away || screenState.isPencilNear
            || CACurrentMediaTime() - pencil.lastUse < PencilTouches.restSeconds)
    }

    func setPencil(isOn: Bool) {
        releaseHeldTouches()
        productivity.devices.wantsPencil = isOn
        PencilPreference.save(isOn, to: productivityConfig.toolbarDefaults)
    }

    func endPencil() {
        setPencil(isOn: false)
    }

    func pencilTapped() {
        guard productivity.deviceTouches.pencil.engine.mode != .down, isPencilKnown, isEffectiveInputEnabled else {
            return
        }
        setPencil(isOn: !wantsPencil)
    }

    func usePencil(_ change: (inout PencilStrokeEngine) -> [InputEvent]) {
        cancelScrollMomentum(emitEndedIfDispatched: true)
        pausePictureMotion()
        sendPencil(change(&productivity.deviceTouches.pencil.engine))
        noteDeviceTouch()
        productivity.deviceTouches.pencil.lastUse = CACurrentMediaTime()
        productivity.deviceTouches.pencil.leaving?.cancel()
        guard productivity.deviceTouches.pencil.engine.mode == .near else {
            return
        }
        productivity.deviceTouches.pencil.leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(PencilStrokeEngine.nearSeconds))
            guard let self, !Task.isCancelled else {
                return
            }
            sendPencil(productivity.deviceTouches.pencil.engine.left())
        }
    }

    func cancelPencil() -> [InputEvent] {
        productivity.deviceTouches.pencil.leaving?.cancel()
        let lift = productivity.deviceTouches.pencil.engine.cancelled()
        return lift + productivity.deviceTouches.pencil.engine.left()
    }

    func recordDispatchedPencil(_ input: PencilInput) {
        productivity.deviceTouches.pencil.onTheMac = switch input {
        case .hover, .up, .cancel: .near
        case .down, .move: .down
        case .leave: .away
        }
    }

    func shouldForwardPencilRelease(_ input: PencilInput) -> Bool {
        let mode = productivity.deviceTouches.pencil.onTheMac
        switch input {
        case .up, .cancel:
            guard mode == .down else {
                return false
            }
        case .leave:
            guard mode != .away else {
                return false
            }
        case .hover, .down, .move:
            return true
        }
        recordDispatchedPencil(input)
        return true
    }

    private func sendPencil(_ events: [InputEvent]) {
        for case let .device(.pencil(input)) in events {
            if let point = input.samples.last?.point {
                cursorState.applyAbsolutePosition(
                    normalizedX: CGFloat(point.x),
                    normalizedY: CGFloat(point.y),
                    isFromMouse: false
                )
            }
        }
        for event in events {
            if event.isRelease {
                enqueueInputEvents([event], allowWhileViewOnly: true, allowWhileUnfocused: true)
            } else {
                enqueueInputEvents([event])
            }
        }
    }
}
