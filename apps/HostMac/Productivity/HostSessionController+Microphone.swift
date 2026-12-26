import CoreProtocol
import Foundation
import NetworkAdapters

@MainActor
protocol MicrophoneDemandObserving: AnyObject {
    func start(onChange: @escaping @MainActor ([MicrophoneListener]) -> Void)
    func stop()
}

@MainActor
protocol VirtualMicrophoneFeeding: AnyObject {
    func open()
    func play(_ packet: AudioFramePacket)
    func close()
}

struct HostMicrophoneDevice {
    let demand: any MicrophoneDemandObserving
    let voice: any VirtualMicrophoneFeeding
}

extension HostSessionController {
    var isPhoneMicrophoneOn: Bool {
        productivity.microphone.isOn
    }

    func blockMicrophone(_ isBlocked: Bool) {
        guard let sessionID = productivity.microphoneSessionID, let host = sessionArbiter else {
            return
        }
        applyMicrophone(productivity.microphone.blockChanged(to: isBlocked), sessionID: sessionID, on: host)
    }

    func reconcileMicrophone(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let device = microphoneDevice else {
            return
        }
        if productivity.clientActivity == .privacyLocked {
            applyMicrophone(productivity.microphone.phoneWentAway(), sessionID: sessionID, on: host)
        }
        guard await host.negotiatedFeatures(for: sessionID)?.contains(.microphone) == true,
              activeSessionID == sessionID, productivity.microphoneSessionID != sessionID
        else {
            return
        }
        productivity.microphoneSessionID = sessionID
        _ = productivity.microphone.blockChanged(to: isViewOnly || isForcedViewOnly)
        device.demand.start { [weak self] listeners in
            guard let self, productivity.microphoneSessionID == sessionID else {
                return
            }
            let effects = productivity.microphone.listenersChanged(to: listeners)
            applyMicrophone(effects, sessionID: sessionID, on: host)
        }
    }

    func handleMicrophoneControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) -> Bool {
        guard case let .device(.microphone(isOn, revision)) = message else {
            return false
        }
        let canPlay = productivity.clientActivity != .privacyLocked
        let effects = productivity.microphone.phoneAnswered(isOn: isOn && canPlay, revision: revision)
        applyMicrophone(effects, sessionID: sessionID, on: host)
        return true
    }

    func receivePhoneVoice(_ packet: AudioFramePacket, sessionID: UUID, on host: HostSessionArbiter) {
        applyMicrophone(productivity.microphone.received(packet), sessionID: sessionID, on: host)
    }

    func stopPhoneMicrophone() {
        guard let sessionID = productivity.microphoneSessionID, let host = sessionArbiter else {
            return
        }
        applyMicrophone(productivity.microphone.stoppedOnTheMac(), sessionID: sessionID, on: host)
    }

    func endMicrophone(forSession sessionID: UUID?) {
        if let sessionID, let owner = productivity.microphoneSessionID, owner != sessionID {
            return
        }
        microphoneDevice?.demand.stop()
        productivity.microphoneSessionID = nil
        if productivity.microphone.sessionEnded().contains(.closeDevice) {
            microphoneDevice?.voice.close()
        }
        notifyBadgeObserver()
    }

    private func applyMicrophone(
        _ effects: [MacMicrophone.Effect],
        sessionID: UUID,
        on host: HostSessionArbiter
    ) {
        for effect in effects {
            switch effect {
            case let .play(packet):
                microphoneDevice?.voice.play(packet)
            case .openDevice:
                microphoneDevice?.voice.open()
                notifyBadgeObserver()
            case .closeDevice:
                microphoneDevice?.voice.close()
                notifyBadgeObserver()
            case let .tellPhone(listeners):
                sendNewest(
                    .microphoneListeners,
                    .device(.microphoneListeners(listeners)),
                    sessionID: sessionID,
                    on: host
                )
            }
        }
    }
}
