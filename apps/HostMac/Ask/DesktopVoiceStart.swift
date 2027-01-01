import Foundation

extension DesktopAsk {
    func turnOnAndTalk(on mac: HostSessionController) async {
        mac.turnAsk(true)
        await talkNow(on: mac)
    }

    func talkNow(on mac: HostSessionController) async {
        let isWanted = talk.makeWish()
        guard !talk.isOn, await prepareSpeech(on: mac, while: isWanted), isWanted(), !talk.isOn else { return }
        await pressMicrophone(on: mac, while: isWanted)
    }

    func turnOn(on mac: HostSessionController) async {
        mac.turnAsk(true)
        await prepareSpeech(on: mac) { false }
    }

    func speakEnglish(on mac: HostSessionController) async {
        let (wasOn, wasByPhone) = (talk.isOn, talk.phone != nil)
        endTalk()
        speak("en-US", on: mac)
        guard !wasByPhone else { return }
        let isWanted = talk.makeWish()
        guard await prepareSpeech(on: mac, while: isWanted), wasOn else { return }
        await pressMicrophone(on: mac, while: isWanted)
    }

    func speak(_ language: String, on mac: HostSessionController) {
        let options = mac.ask.services.preferences
        let before = options.locale
        options.language = language
        if talk.phone != nil, options.locale != before { endTalk() }
        forgetSpeechFault()
    }

    func use(_ engine: DesktopSpeech.Engine, on mac: HostSessionController) {
        mac.ask.services.preferences.speech.select(engine)
        forgetSpeechFault()
    }

    private func forgetSpeechFault() {
        switch talk.notice {
        case .fault(.speechFile), .fault(.unknownLanguage): talk.notice = nil
        default: break
        }
    }

    @discardableResult
    private func prepareSpeech(
        on mac: HostSessionController, while isWanted: @MainActor () -> Bool = { true }
    ) async -> Bool {
        let options = mac.ask.services.preferences
        guard options.speech.selected == .apple else { return true }
        let setup = options.speech.language
        await setup.check(options.locale)
        guard mac.ask.isOn else { return false }
        if case .ready = setup.status { return true }
        setup.download()
        guard isWanted() else { return false }
        switch setup.status {
        case let .missing(name), let .failed(name), let .downloading(name, _):
            talk.notice = .fault(.speechFile(name))
        case .unavailable: fail(.unsupportedLocale, on: mac)
        case .ready, .checking: break
        }
        return false
    }

    func fail(_ error: DictationBackendError?, on mac: HostSessionController) {
        let options = mac.ask.services.preferences
        guard let error, let fault = DesktopVoiceFault(
            error, locale: options.locale, microphones: options.microphoneChoices
        ) else { return }
        talk.notice = .fault(fault)
        if case .speechFile = fault { Task { await options.speech.language.check(options.locale) } }
    }
}
