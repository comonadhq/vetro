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
        #expect(phone.phase == asks(1, call))
        #expect(phone.allowShown() == [.startCapture])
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
        #expect(phone.phase == asks(2, recorder))
        #expect(phone.personStopped() == [.tellMac(isOn: false, revision: 2)])
        #expect(phone.listenersChanged(to: list(3, recorder)) == [.tellMac(isOn: false, revision: 3)])
        #expect(phone.phase == .off)
        #expect(phone.listenersChanged(to: list(4, call)) == [.startCapture])

        var crowd = onForTheCall()
        _ = crowd.listenersChanged(to: list(2, .others))
        #expect(crowd.allowShown() == [.startCapture])
        _ = crowd.captureStarted()
        #expect(crowd.listenersChanged(to: list(3, .others, call)) == [.stopCapture])
        #expect(crowd.phase == asks(3, .others))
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
        #expect(phone.phase == asks(2, twin))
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
        #expect(hidden.phase == asks(1, call))
        #expect(hidden.interrupted().isEmpty)

        var early = PhoneMicrophone()
        _ = early.listenersChanged(to: list(1, call))
        _ = early.allowShown()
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
        #expect(hidden.phase == asks(3, call))

        var asking = onForTheCall()
        _ = asking.listenersChanged(to: list(2, call, recorder))
        #expect(asking.interrupted().isEmpty)
        #expect(asking.phase == asks(2, call, recorder))

        var stopped = onForTheCall()
        _ = stopped.listenersChanged(to: MicrophoneListeners(revision: 2, endsConsent: true, all: []))
        #expect(stopped.listenersChanged(to: list(3, call)).isEmpty)
        #expect(stopped.phase == asks(3, call))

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
            _ = phone.allowShown()
            if !startsOnly {
                _ = phone.captureStarted()
            }
            #expect(phone.personStopped() == [.stopCapture, .tellMac(isOn: false, revision: 3)])
            #expect(phone.listenersChanged(to: list(4)).isEmpty)
            #expect(phone.listenersChanged(to: list(5, call)).isEmpty)
            #expect(phone.phase == asks(5, call))
        }
    }

    @Test("Allow holds only for the question that was on the screen [control:mic-exact]")
    func allowHoldsForTheShownQuestion() {
        var phone = PhoneMicrophone()
        _ = phone.listenersChanged(to: list(1, call))
        let shown = MicrophoneQuestion(revision: 1, listeners: [call])
        for (revision, apps) in [(UInt32(2), [call, recorder]), (3, [call])] {
            _ = phone.listenersChanged(to: MicrophoneListeners(revision: revision, all: apps))
            #expect(phone.personAllowed(shown).isEmpty)
            #expect(phone.phase == .asks(MicrophoneQuestion(revision: revision, listeners: apps)))
        }
        #expect(phone.allowShown() == [.startCapture])

        var wider = onForTheCall()
        _ = wider.listenersChanged(to: list(2, call, recorder))
        let onlyTheNewApp = MicrophoneQuestion(revision: 2, listeners: [recorder])
        #expect(wider.phase == .asks(onlyTheNewApp))
        _ = wider.interrupted()
        #expect(wider.personAllowed(onlyTheNewApp).isEmpty)
        #expect(wider.phase == asks(2, call, recorder))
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
        for seed in UInt64(1) ... 1000 {
            var exchange = Exchange(seed: seed)
            for _ in 0 ..< 100 {
                exchange.step(call: call, recorder: recorder)
                var settled = exchange
                settled.deliverAll()
                if !settled.mac.received(packet).isEmpty {
                    #expect(!settled.listening.isEmpty)
                    #expect(settled.allowed.isSuperset(of: settled.listening))
                }
            }
            #expect(exchange.mac.sessionEnded().count <= 1)
            #expect(exchange.mac.received(packet).isEmpty)
        }
    }

    private func list(_ revision: UInt32, _ all: MicrophoneListener...) -> MicrophoneListeners {
        MicrophoneListeners(revision: revision, all: all)
    }

    private func asks(_ revision: UInt32, _ listeners: MicrophoneListener...) -> PhoneMicrophone.Phase {
        .asks(MicrophoneQuestion(revision: revision, listeners: listeners))
    }

    private func onForTheCall() -> PhoneMicrophone {
        var phone = PhoneMicrophone()
        _ = phone.listenersChanged(to: list(1, call))
        _ = phone.allowShown()
        _ = phone.captureStarted()
        return phone
    }
}

private extension PhoneMicrophone {
    var shownQuestion: MicrophoneQuestion? {
        if case let .asks(question) = phase { question } else { nil }
    }

    mutating func allowShown() -> [Effect] {
        shownQuestion.map { personAllowed($0) } ?? []
    }
}

private struct Exchange {
    var mac = MacMicrophone()
    var phone = PhoneMicrophone()
    var listening: [MicrophoneListener] = []
    var allowed: Set<MicrophoneListener> = []
    private var seen: MicrophoneQuestion?
    private var toPhone: [MicrophoneListeners] = []
    private var toMac: [PhoneMicrophone.Effect] = []
    private var random: SeededGenerator

    init(seed: UInt64) {
        random = SeededGenerator(seed: seed)
    }

    mutating func deliverAll() {
        while !toPhone.isEmpty || !toMac.isEmpty {
            readList()
            readAnswer()
        }
    }

    mutating func step(call: MicrophoneListener, recorder: MicrophoneListener) {
        switch Int.random(in: 0 ..< 30, using: &random) {
        case 0, 1, 2, 3:
            listening = [call, recorder].filter { _ in Bool.random(using: &random) }
            send(mac.listenersChanged(to: listening))
        case 4: send(mac.blockChanged(to: Bool.random(using: &random)))
        case 5: send(Bool.random(using: &random) ? mac.stoppedOnTheMac() : mac.phoneWentAway())
        case 6 ..< 14: readList()
        case 14 ..< 20: readAnswer()
        default: stepOnThePhone()
        }
    }

    private mutating func readList() {
        guard !toPhone.isEmpty else {
            return
        }
        let list = toPhone.removeFirst()
        allowed = list.endsConsent ? [] : allowed
        seen = phone.shownQuestion
        send(phone.listenersChanged(to: list))
    }

    private mutating func readAnswer() {
        if !toMac.isEmpty, case let .tellMac(isOn, revision) = toMac.removeFirst() {
            send(mac.phoneAnswered(isOn: isOn, revision: revision))
        }
    }

    private mutating func stepOnThePhone() {
        switch Int.random(in: 0 ..< 12, using: &random) {
        case 0 ..< 5:
            let answered = Bool.random(using: &random) ? seen : phone.shownQuestion
            if let answered {
                allowed.formUnion(phone.shownQuestion == answered ? answered.listeners : [])
                send(phone.personAllowed(answered))
            }
        case 5 ..< 10: send(phone.captureStarted())
        case 10:
            allowed = []
            send(phone.interrupted())
        default:
            if let question = phone.shownQuestion {
                allowed.subtract(question.listeners)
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

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
