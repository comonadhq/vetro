import CoreProtocol
import Foundation
import Testing

@Suite("The question for the phone microphone")
struct MicrophoneConsentTests {
    private let call = MicrophoneListener(id: 1, name: "Call")
    private let recorder = MicrophoneListener(id: 2, name: "Recorder")

    @Test("The voice starts only after a tap, and the same app does not ask again [control:mic-ask]")
    func voiceStartsAfterATap() {
        var phone = PhoneMicrophone()
        #expect(phone.listenersChanged(to: list(1, call)).isEmpty)
        #expect(phone.phase == .asks([call]))
        #expect(phone.personAllowed() == [.startCapture])
        #expect(phone.captureStarted() == [.tellMac(isOn: true, revision: 1)])
        #expect(phone.phase == .on)
        #expect(phone.listenersChanged(to: list(2)) == [.stopCapture])
        #expect(phone.listenersChanged(to: list(3, call)) == [.startCapture])
        #expect(phone.captureStarted() == [.tellMac(isOn: true, revision: 3)])
    }

    @Test("A new app makes the voice silent until the person answers [control:mic-new-app]")
    func newAppAsksAgain() {
        var phone = onForTheCall()
        #expect(phone.listenersChanged(to: list(2, call, recorder)) == [.stopCapture])
        #expect(phone.phase == .asks([recorder]))
        #expect(phone.personStopped() == [.tellMac(isOn: false, revision: 2)])
        #expect(phone.listenersChanged(to: list(3, recorder)) == [.tellMac(isOn: false, revision: 3)])
        #expect(phone.phase == .off)
        #expect(phone.listenersChanged(to: list(4, call)) == [.startCapture])

        var crowd = onForTheCall()
        _ = crowd.listenersChanged(to: list(2, .others))
        #expect(crowd.personAllowed() == [.startCapture])
        _ = crowd.captureStarted()
        #expect(crowd.listenersChanged(to: list(3, .others, call)) == [.stopCapture])
        #expect(crowd.phase == .asks([.others]))
    }

    @Test("A second app with the same name asks for itself [control:mic-same-name]")
    func nameIsNoIdentity() {
        let twin = MicrophoneListener(id: 7, name: "Call")
        var mac = MacMicrophone()
        _ = mac.listenersChanged(to: [call])
        _ = mac.phoneAnswered(isOn: true, revision: 1)
        #expect(mac.listenersChanged(to: [twin]) == [.closeDevice, .tellPhone(list(2, twin))])
        var phone = onForTheCall()
        #expect(phone.listenersChanged(to: list(2, twin)) == [.stopCapture])
        #expect(phone.phase == .asks([twin]))
        var crowd = MacMicrophone()
        #expect(crowd.listenersChanged(to: [.others]) == [.tellPhone(list(1, .others))])
        #expect(crowd.listenersChanged(to: [.others]) == [.tellPhone(list(2, .others))])
    }

    @Test("Each end stops the voice one time, and the next start needs a tap [control:mic-phone-end]")
    func eachEndStopsTheVoice() {
        var stopped = onForTheCall()
        #expect(stopped.personStopped() == [.stopCapture, .tellMac(isOn: false, revision: 1)])
        #expect(stopped.personStopped().isEmpty)
        #expect(stopped.listenersChanged(to: list(2, call, recorder)) == [.tellMac(isOn: false, revision: 2)])

        var hidden = onForTheCall()
        #expect(hidden.interrupted() == [.stopCapture, .tellMac(isOn: false, revision: 1)])
        #expect(hidden.phase == .asks([call]))
        #expect(hidden.interrupted().isEmpty)

        var early = PhoneMicrophone()
        _ = early.listenersChanged(to: list(1, call))
        _ = early.personAllowed()
        #expect(early.sessionEnded() == [.stopCapture])
        #expect(early.captureStarted() == [.stopCapture])
        #expect(early == PhoneMicrophone())
    }

    @Test("A hidden phone and a stop on the Mac both forget the consent [control:mic-forget]")
    func consentEndsWithEachStop() {
        var hidden = onForTheCall()
        _ = hidden.listenersChanged(to: list(2))
        #expect(hidden.interrupted().isEmpty)
        #expect(hidden.listenersChanged(to: list(3, call)).isEmpty)
        #expect(hidden.phase == .asks([call]))

        var asking = onForTheCall()
        _ = asking.listenersChanged(to: list(2, call, recorder))
        #expect(asking.interrupted().isEmpty)
        #expect(asking.phase == .asks([call, recorder]))

        var stopped = onForTheCall()
        _ = stopped.listenersChanged(to: MicrophoneListeners(revision: 2, endsConsent: true, all: []))
        #expect(stopped.listenersChanged(to: list(3, call)).isEmpty)
        #expect(stopped.phase == .asks([call]))

        var mac = MacMicrophone()
        _ = mac.listenersChanged(to: [call])
        _ = mac.phoneAnswered(isOn: true, revision: 1)
        let silent = MicrophoneListeners(revision: 2, endsConsent: true, all: [])
        #expect(mac.blockChanged(to: true) == [.closeDevice, .tellPhone(silent)])
        #expect(mac.blockChanged(to: true).isEmpty)
        #expect(mac.listenersChanged(to: [recorder]).isEmpty)
        #expect(mac.blockChanged(to: false) == [.tellPhone(list(3, recorder))])
        _ = mac.stoppedOnTheMac()
        _ = mac.blockChanged(to: true)
        #expect(mac.blockChanged(to: false).isEmpty)
        #expect(mac.listenersChanged(to: [call]).isEmpty)
    }

    @Test("A stop on the phone forgets each app of the Session, also an earlier one [control:mic-stop-all]")
    func stopForgetsEachApp() {
        for startsOnly in [true, false] {
            var phone = onForTheCall()
            _ = phone.listenersChanged(to: list(2))
            _ = phone.listenersChanged(to: list(3, recorder))
            _ = phone.personAllowed()
            if !startsOnly {
                _ = phone.captureStarted()
            }
            #expect(phone.personStopped() == [.stopCapture, .tellMac(isOn: false, revision: 3)])
            #expect(phone.listenersChanged(to: list(4)).isEmpty)
            #expect(phone.listenersChanged(to: list(5, call)).isEmpty)
            #expect(phone.phase == .asks([call]))
        }
    }

    @Test("The Mac plays only for the list that the phone agreed to [control:mic-mac-revision]")
    func macNeedsTheAnswerForItsList() throws {
        let packet = try AudioFramePacket.voice(sequence: 1, timestampUs: 0, payload: Data([1]))
        var mac = MacMicrophone()
        #expect(mac.phoneAnswered(isOn: true, revision: 0).isEmpty)
        #expect(mac.listenersChanged(to: [call]) == [.tellPhone(list(1, call))])
        #expect(mac.received(packet).isEmpty)
        #expect(mac.phoneAnswered(isOn: true, revision: 1) == [.openDevice])
        #expect(mac.phoneAnswered(isOn: true, revision: 1).isEmpty)
        #expect(mac.received(packet) == [.play(packet)])
        #expect(mac.listenersChanged(to: [call]).isEmpty)
        #expect(mac.listenersChanged(to: [call, recorder]) == [.closeDevice, .tellPhone(list(2, call, recorder))])
        #expect(mac.phoneAnswered(isOn: true, revision: 1).isEmpty)
        #expect(mac.received(packet).isEmpty)
        #expect(mac.phoneAnswered(isOn: true, revision: 2) == [.openDevice])
        #expect(mac.phoneAnswered(isOn: false, revision: 2) == [.closeDevice])
        let music = try AudioFramePacket(
            sequence: 1, timestampUs: 0, codec: .opus, sampleRateHz: 48000, channelCount: 2, payload: Data([1])
        )
        _ = mac.phoneAnswered(isOn: true, revision: 2)
        #expect(mac.received(music).isEmpty)
    }

    @Test("A stop on the Mac holds until no app listens, and each end closes the device [control:mic-mac-end]")
    func macStopHolds() {
        var mac = MacMicrophone()
        #expect(mac.stoppedOnTheMac().isEmpty)
        _ = mac.listenersChanged(to: [call])
        _ = mac.phoneAnswered(isOn: true, revision: 1)
        #expect(mac.stoppedOnTheMac() == [
            .closeDevice,
            .tellPhone(MicrophoneListeners(revision: 2, endsConsent: true, all: []))
        ])
        #expect(mac.phoneAnswered(isOn: true, revision: 2).isEmpty)
        #expect(mac.listenersChanged(to: [call, recorder]).isEmpty)
        #expect(mac.listenersChanged(to: []).isEmpty)
        #expect(mac.listenersChanged(to: [call]) == [.tellPhone(list(3, call))])
        _ = mac.phoneAnswered(isOn: true, revision: 3)
        #expect(mac.sessionEnded() == [.closeDevice])
        #expect(mac == MacMicrophone())
    }

    @Test("In each order of events, the Mac plays only for apps that the person allowed [control:mic-laws]")
    func randomEventsKeepTheConsent() throws {
        let packet = try AudioFramePacket.voice(sequence: 1, timestampUs: 0, payload: Data([1]))
        for _ in 0 ..< 200 {
            var exchange = Exchange()
            for _ in 0 ..< 40 {
                exchange.step(call: call, recorder: recorder)
                if !exchange.mac.received(packet).isEmpty {
                    #expect(!exchange.listening.isEmpty)
                    #expect(exchange.hasOpenAnswer || exchange.allowed.isSuperset(of: exchange.listening))
                }
            }
            #expect(exchange.mac.sessionEnded().count <= 1)
            #expect(exchange.mac.received(packet).isEmpty)
        }
    }

    private func list(_ revision: UInt32, _ all: MicrophoneListener...) -> MicrophoneListeners {
        MicrophoneListeners(revision: revision, all: all)
    }

    private func onForTheCall() -> PhoneMicrophone {
        var phone = PhoneMicrophone()
        _ = phone.listenersChanged(to: list(1, call))
        _ = phone.personAllowed()
        _ = phone.captureStarted()
        return phone
    }
}

private struct Exchange {
    var mac = MacMicrophone()
    var phone = PhoneMicrophone()
    var listening: [MicrophoneListener] = []
    var allowed: Set<MicrophoneListener> = []
    private var toPhone: [MicrophoneListeners] = []
    private var toMac: [PhoneMicrophone.Effect] = []

    init() {}

    var hasOpenAnswer: Bool {
        !toMac.isEmpty
    }

    mutating func step(call: MicrophoneListener, recorder: MicrophoneListener) {
        switch Int.random(in: 0 ..< 10) {
        case 0:
            listening = [call, recorder].filter { _ in Bool.random() }
            send(mac.listenersChanged(to: listening))
        case 1: send(mac.blockChanged(to: Bool.random()))
        case 2: send(Bool.random() ? mac.stoppedOnTheMac() : mac.phoneWentAway())
        case 3, 4: readList()
        case 5, 6: readAnswer()
        default: stepOnThePhone()
        }
    }

    private mutating func readList() {
        guard !toPhone.isEmpty else {
            return
        }
        let list = toPhone.removeFirst()
        allowed = list.endsConsent ? [] : allowed
        send(phone.listenersChanged(to: list))
    }

    private mutating func readAnswer() {
        if !toMac.isEmpty, case let .tellMac(isOn, revision) = toMac.removeFirst() {
            send(mac.phoneAnswered(isOn: isOn, revision: revision))
        }
    }

    private mutating func stepOnThePhone() {
        switch Int.random(in: 0 ..< 5) {
        case 0, 1:
            if case let .asks(asked) = phone.phase {
                allowed.formUnion(asked)
            }
            send(phone.personAllowed())
        case 2: send(phone.captureStarted())
        case 3:
            allowed = []
            send(phone.interrupted())
        default:
            if case let .asks(asked) = phone.phase {
                allowed.subtract(asked)
            } else if phone.phase != .off {
                allowed = []
            }
            send(phone.personStopped())
        }
    }

    private mutating func send(_ effects: [MacMicrophone.Effect]) {
        for case let .tellPhone(list) in effects {
            toPhone.append(list)
        }
    }

    private mutating func send(_ effects: [PhoneMicrophone.Effect]) {
        toMac += effects.filter { $0 != .startCapture && $0 != .stopCapture }
    }
}
