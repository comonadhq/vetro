import CoreProtocol
import Foundation
import QuartzCore

@MainActor
protocol VoiceCapturing: AnyObject {
    func start(
        onPacket: @escaping @MainActor (Data) -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) async throws
    func stop()
}

struct ClientMicrophone {
    var question = PhoneMicrophone()
    var hasProblem = false
    var isInBackground = false
    var startNumber = 0
}

extension WorkspaceStore {
    var microphonePhase: PhoneMicrophone.Phase {
        productivity.devices.microphone.question.phase
    }

    var microphoneQuestion: String? {
        guard case let .asks(listeners) = microphonePhase, canUseMicrophone else {
            return nil
        }
        return Self.names(of: listeners)
    }

    private var canUseMicrophone: Bool {
        connectionState.isConnected && isEffectiveInputEnabled && !faceIDLockController.shouldBlockVideoFrames
            && !productivity.devices.microphone.isInBackground
    }

    func microphoneListenersChanged(to listeners: MicrophoneListeners) {
        pauseMicrophoneIfHidden()
        productivity.devices.microphone.hasProblem = false
        applyMicrophone(productivity.devices.microphone.question.listenersChanged(to: listeners))
    }

    func allowMicrophone() {
        guard canUseMicrophone else {
            return
        }
        productivity.devices.microphone.hasProblem = false
        applyMicrophone(productivity.devices.microphone.question.personAllowed())
    }

    func stopMicrophone() {
        applyMicrophone(productivity.devices.microphone.question.personStopped())
    }

    func sceneChangedForMicrophone(isInBackground: Bool) {
        productivity.devices.microphone.isInBackground = isInBackground
        pauseMicrophoneIfHidden()
    }

    func pauseMicrophoneIfHidden() {
        if !canUseMicrophone {
            interruptMicrophone()
        }
    }

    func interruptMicrophone() {
        applyMicrophone(productivity.devices.microphone.question.interrupted())
    }

    func endMicrophoneForSessionEnd() {
        applyMicrophone(productivity.devices.microphone.question.sessionEnded())
        productivity.devices.microphone = ClientMicrophone(
            isInBackground: productivity.devices.microphone.isInBackground,
            startNumber: productivity.devices.microphone.startNumber + 1
        )
    }

    private func applyMicrophone(_ effects: [PhoneMicrophone.Effect]) {
        for effect in effects {
            switch effect {
            case .startCapture:
                startVoice()
            case .stopCapture:
                productivityConfig.voiceCapture?.stop()
            case let .tellMac(isOn, revision):
                Task { await sendControlMessage(.device(.microphone(isOn: isOn, revision: revision))) }
            }
        }
    }

    private func startVoice() {
        cancelDictationSynchronously(reason: .userStopped)
        productivity.devices.microphone.startNumber += 1
        let number = productivity.devices.microphone.startNumber
        var sequence: UInt64 = 0
        let onPacket: @MainActor (Data) -> Void = { [weak self] payload in
            self?.sendVoice(payload, sequence: sequence, startNumber: number)
            sequence += 1
        }
        let onEnd: @MainActor () -> Void = { [weak self] in self?.voiceEnded(hasProblem: false, startNumber: number) }
        Task {
            do {
                guard let capture = productivityConfig.voiceCapture else {
                    throw CancellationError()
                }
                try await capture.start(onPacket: onPacket, onEnd: onEnd)
                pauseMicrophoneIfHidden()
                if productivity.devices.microphone.startNumber == number {
                    applyMicrophone(productivity.devices.microphone.question.captureStarted())
                }
            } catch {
                voiceEnded(hasProblem: true, startNumber: number)
            }
        }
    }

    private func voiceEnded(hasProblem: Bool, startNumber: Int) {
        guard productivity.devices.microphone.startNumber == startNumber,
              microphonePhase == .starts || microphonePhase == .on
        else {
            return
        }
        productivity.devices.microphone.hasProblem = hasProblem
        interruptMicrophone()
    }

    private func sendVoice(_ payload: Data, sequence: UInt64, startNumber: Int) {
        guard microphonePhase == .on, canUseMicrophone,
              productivity.devices.microphone.startNumber == startNumber,
              let transport = activeTransport,
              let packet = try? AudioFramePacket.voice(
                  sequence: sequence,
                  timestampUs: UInt64(CACurrentMediaTime() * 1_000_000),
                  payload: payload
              ),
              let frame = try? WireFrame(channel: .audio, payload: packet.encode())
        else {
            return
        }
        Task { try? await transport.sendFrame(frame) }
    }

    private static func names(of listeners: [MicrophoneListener]) -> String {
        listeners
            .map { $0.name ?? String(localized: "A Mac app") }
            .formatted(.list(type: .and))
    }
}
