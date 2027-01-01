import CoreProtocol
import Foundation
import NetworkAdapters
import Observation

@MainActor
@Observable
final class PhoneEars {
    private(set) var ear: PhoneEar?
    @ObservationIgnored private var openedBar = false

    var asking: PhoneEar? {
        ear?.phase == .asks ? ear : nil
    }

    func take(_ next: PhoneEar, on mac: HostSessionController) async {
        if let ear {
            if ear.phase == .hears { mac.ask.services.desktop.endTalk() }
            ear.end(.stopped)
        }
        ear = next
        await next.follow(on: mac)
        guard ear === next else { return }
        ear = nil
        if openedBar, !mac.ask.isOn { mac.ask.services.panel.close() }
        openedBar = false
    }

    fileprivate func showBar(on mac: HostSessionController) {
        openedBar = openedBar || mac.ask.services.panel.window == nil
        mac.ask.services.panel.show(mac, takesKeys: false)
    }
}

@MainActor
@Observable
final class PhoneEar {
    enum Phase: Equatable {
        case waits, asks, hears, ended
    }

    static let watchPause = Duration.milliseconds(100)
    static let longestFinish = Duration.seconds(1)

    let name: String
    private(set) var phase = Phase.waits
    @ObservationIgnored private let line: WordLine<MacEar, PhoneWords>
    @ObservationIgnored private let states: AsyncStream<MacEar.State>
    @ObservationIgnored private let nextState: AsyncStream<MacEar.State>.Continuation
    @ObservationIgnored private(set) var language = "en-US"
    @ObservationIgnored private var rules = MacWordLine()
    @ObservationIgnored private var told: MacEar.State?
    @ObservationIgnored private var ending: MacEar.End?
    @ObservationIgnored private var sentence: PhoneSentence?
    @ObservationIgnored private var lastWords = ""
    @ObservationIgnored private var finalWords: CheckedContinuation<String, Never>?

    init(name: String, line: WordLine<MacEar, PhoneWords>) {
        self.name = name
        self.line = line
        (states, nextState) = AsyncStream.makeStream()
    }

    func follow(on mac: HostSessionController) async {
        language = mac.ask.services.preferences.locale.identifier(.bcp47)
        let telling = Task { [line, states] in
            for await state in states { await line.send(.state(state)) }
        }
        watch(mac)
        let watching = Task { [weak mac, waits = mac.ask.services.desktop.waits] in
            while await (try? waits.watch(Self.watchPause)) != nil, let mac { watch(mac) }
        }
        while phase != .ended, let message = await line.next(), line.isAuthorized { hear(message, on: mac) }
        watching.cancel()
        if phase == .hears { watch(mac) }
        if phase != .ended { leave(line.isAuthorized && !Task.isCancelled ? rules.rest : nil, on: mac) }
        await telling.value
        await line.close(saying: ending.map(MacEar.ended))
    }

    func end(_ reason: MacEar.End) {
        guard phase != .ended else {
            return
        }
        ending = reason
        close()
        Task { [line] in await line.close(saying: .ended(reason)) }
    }

    func turnOn(by hand: DesktopHand, on mac: HostSessionController) {
        guard phase == .asks, hand.source != .program else {
            return
        }
        mac.turnAsk(true)
        watch(mac)
    }

    private func watch(_ mac: HostSessionController) {
        guard phase != .ended else {
            return
        }
        let isTalking = phase == .hears
        switch WordLineAdmission(mac.wordLineFacts(isTalking: isTalking)) {
        case .open:
            if phase == .asks { phase = .waits }
            tell(isTalking ? mac.ask.services.desktop.shownToThePhone(on: mac) : .listening)
        case .asks:
            guard !isTalking else {
                return end(.stopped)
            }
            if phase != .asks {
                phase = .asks
                mac.ask.services.phones.showBar(on: mac)
            }
            tell(.askIsOff)
        case let .refused(reason, obstacle):
            end(reason)
            if let obstacle, !isTalking { mac.ask.services.desktop.explain(obstacle, on: mac) }
        }
    }

    private func hear(_ message: PhoneWords, on mac: HostSessionController) {
        watch(mac)
        guard phase != .ended else {
            return
        }
        switch rules.hear(message) {
        case .opened:
            guard phase == .waits, mac.ask.services.desktop.beginTalk(with: self, on: mac) else {
                return end(.lookAtMac)
            }
            phase = .hears
        case let .text(text):
            sentence?.say(text)
        case let .finished(text):
            give(text)
        case let .closed(reason, rest):
            leave(reason.keepsWords ? rest : nil, on: mac)
        case nil:
            break
        }
    }

    private func tell(_ show: MacEar.Show) {
        guard let state = makeState(show, in: language) ?? makeState(show, in: "en-US"), state != told else {
            return
        }
        told = state
        nextState.yield(state)
    }

    private func makeState(_ show: MacEar.Show, in language: String) -> MacEar.State? {
        try? MacEar.State(
            language: language, sentence: rules.sentence, dropsBefore: rules.dropsBefore, show: show
        )
    }

    private func leave(_ rest: MacWordLine.Rest? = nil, on mac: HostSessionController) {
        let (desktop, wasTalking) = (mac.ask.services.desktop, phase == .hears)
        let newest = rest?.newest ?? ""
        let isOpen = sentence != nil && finalWords == nil && desktop.talk.ear.phase == .listening
        let isFinishing = rest != nil && desktop.talk.ear.phase == .finishing || isOpen && !newest.isEmpty
        close(keeping: isOpen ? newest : "", cut: rest?.cut ?? "")
        guard wasTalking else { return }
        desktop.phoneLeft(name, isFinishing: isFinishing, next: isOpen ? "" : newest, on: mac)
    }

    private func close(keeping last: String = "", cut: String = "") {
        phase = .ended
        rules.end()
        lastWords = last
        nextState.finish()
        give(cut)
        if last.isEmpty { sentence?.finish() }
    }

    private func give(_ text: String) {
        guard let finalWords else { return }
        (sentence, self.finalWords) = (nil, nil)
        finalWords.resume(returning: text)
    }
}

extension PhoneEar {
    func open(_ next: PhoneSentence) -> Bool {
        guard phase == .hears else {
            return false
        }
        sentence = next
        if !rules.text.isEmpty { next.say(rules.text) }
        return true
    }

    func finish(_ closing: PhoneSentence) async {
        guard sentence === closing else {
            return closing.finish()
        }
        guard phase == .hears else {
            sentence = nil
            return closing.finish(saying: lastWords)
        }
        rules.cut()
        tell(.working)
        await closing.finish(saying: wordsOfTheCut())
    }

    func drop(_ closing: PhoneSentence) {
        closing.finish()
        guard sentence === closing else {
            return
        }
        give("")
        sentence = nil
        if phase == .hears {
            rules.drop()
            tell(told?.show ?? .listening)
        }
    }

    func dropEarlyWords() {
        guard phase == .hears, sentence == nil, !rules.text.isEmpty else {
            return
        }
        rules.drop()
        tell(told?.show ?? .listening)
    }

    private func wordsOfTheCut() async -> String {
        let limit = Task {
            guard await (try? Task.sleep(for: Self.longestFinish)) != nil else { return }
            give(rules.giveUp() ?? "")
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { finalWords = $0 }
    }
}

final class PhoneSentence: DictationTranscribingSession {
    let events: AsyncStream<DictationStreamEvent>
    private let input: AsyncStream<DictationStreamEvent>.Continuation
    private let ear: PhoneEar

    init(_ ear: PhoneEar) {
        self.ear = ear
        (events, input) = AsyncStream.makeStream()
    }

    func say(_ text: String) {
        input.yield(.volatile(text))
    }

    func finish(saying text: String = "") {
        if !text.isEmpty { input.yield(.finalized(text)) }
        input.finish()
    }

    func finishGracefully() async {
        await ear.finish(self)
    }

    func cancelImmediately() async {
        await ear.drop(self)
    }
}

struct PhoneEarInput: DictationInput {
    let ear: PhoneEar

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        .granted
    }

    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        let sentence = PhoneSentence(ear)
        guard await ear.language == locale.identifier(.bcp47), await isStillAuthorized(),
              await ear.open(sentence) else {
            throw .analyzerFailed("The phone isn’t the microphone now.")
        }
        return sentence
    }
}
