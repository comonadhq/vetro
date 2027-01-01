import CoreProtocol
import Foundation
import QuartzCore

@MainActor
protocol VoiceCapturing: AnyObject {
    func start(
        onPacket: @escaping @MainActor (Data) -> Void,
        onEnd: @escaping @MainActor () -> Void
    ) async throws -> any RunningVoice
}

@MainActor
protocol RunningVoice: AnyObject {
    func stop()
}

struct CallMicrophone {
    var capture: (any VoiceCapturing)?
    var badge: any MicrophoneBadgeShowing = MicrophoneBadgeWindow()

    var features: ProtocolFeatureSet {
        capture == nil ? [] : .microphone
    }
}

struct ClientMicrophone {
    static let restSeconds: TimeInterval = TapRest.time / .seconds(1)

    var question = PhoneMicrophone()
    var shown: (question: MicrophoneQuestion, since: TimeInterval)?
    var hasProblem = false
    var isInBackground = false
    var startNumber = 0
    var badgeRest = TapRest()
    var starting: Task<Void, Never>?
    var voice: (any RunningVoice)?
}

extension WorkspaceStore {
    var microphonePhase: PhoneMicrophone.Phase {
        productivity.devices.microphone.question.phase
    }

    var isMicrophoneRunning: Bool {
        microphonePhase == .starts || microphonePhase == .on
    }

    var microphoneQuestion: MicrophoneQuestion? {
        guard case let .asks(question) = microphonePhase, canUseMicrophone else {
            return nil
        }
        return question
    }

    var answerableMicrophoneQuestion: MicrophoneQuestion? {
        isSceneActive && !isModalPresented ? microphoneQuestion : nil
    }

    func microphoneQuestionShows(_ question: MicrophoneQuestion, at time: TimeInterval = CACurrentMediaTime()) {
        productivity.devices.microphone.shown = (question, time)
    }

    func microphoneQuestionHides(_ question: MicrophoneQuestion) {
        if productivity.devices.microphone.shown?.question == question {
            productivity.devices.microphone.shown = nil
        }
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

    func allowMicrophone(_ question: MicrophoneQuestion, at time: TimeInterval = CACurrentMediaTime()) {
        guard canUseMicrophone, let shown = productivity.devices.microphone.shown, shown.question == question,
              time - shown.since >= ClientMicrophone.restSeconds
        else {
            return
        }
        productivity.devices.microphone.hasProblem = false
        applyMicrophone(productivity.devices.microphone.question.personAllowed(question))
    }

    func stopMicrophone() {
        applyMicrophone(productivity.devices.microphone.question.personStopped())
    }

    func stopMicrophoneOnTheBadge(at now: ContinuousClock.Instant = .now) {
        if productivity.devices.microphone.badgeRest.isOver(at: now) {
            stopMicrophone()
        }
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
            startNumber: productivity.devices.microphone.startNumber
        )
    }

    private func applyMicrophone(_ effects: [PhoneMicrophone.Effect]) {
        for effect in effects {
            switch effect {
            case .startCapture:
                startVoice()
            case .stopCapture:
                endVoice()
            case let .tellMac(isOn, revision):
                Task { await sendControlMessage(.device(.microphone(isOn: isOn, revision: revision))) }
            }
        }
    }

    private func startVoice() {
        cancelDictationSynchronously(reason: .userStopped)
        productivity.devices.microphone.startNumber += 1
        productivity.devices.microphone.badgeRest.start()
        let number = productivity.devices.microphone.startNumber
        guard let capture = productivityConfig.callMicrophone.capture, canUseMicrophone,
              productivityConfig.callMicrophone.badge.show(for: self)
        else {
            voiceEnded(hasProblem: true, startNumber: number)
            return
        }
        var sequence: UInt64 = 0
        let onPacket: @MainActor (Data) -> Void = { [weak self] payload in
            self?.sendVoice(payload, sequence: sequence, startNumber: number)
            sequence += 1
        }
        let onEnd: @MainActor () -> Void = { [weak self] in self?.voiceEnded(hasProblem: false, startNumber: number) }
        productivity.devices.microphone.starting = Task {
            do {
                let voice = try await capture.start(onPacket: onPacket, onEnd: onEnd)
                guard productivity.devices.microphone.startNumber == number else {
                    voice.stop()
                    return
                }
                productivity.devices.microphone.voice = voice
                pauseMicrophoneIfHidden()
                applyMicrophone(productivity.devices.microphone.question.captureStarted())
            } catch {
                voiceEnded(hasProblem: true, startNumber: number)
            }
        }
    }

    private func endVoice() {
        productivity.devices.microphone.startNumber += 1
        productivity.devices.microphone.starting?.cancel()
        productivity.devices.microphone.starting = nil
        productivity.devices.microphone.voice?.stop()
        productivity.devices.microphone.voice = nil
        productivityConfig.callMicrophone.badge.hide()
    }

    private func voiceEnded(hasProblem: Bool, startNumber: Int) {
        guard productivity.devices.microphone.startNumber == startNumber, isMicrophoneRunning else {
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
}
