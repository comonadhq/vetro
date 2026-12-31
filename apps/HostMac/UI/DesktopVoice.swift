import AVFAudio
import NaturalLanguage
import SwiftUI

private let palette = KitPalette.standard

@MainActor
protocol AnswerSpeech: AnyObject {
    var isSpeaking: Bool { get }
    func read(_ answer: String)
    func stop()
}

@MainActor
final class MacAnswerSpeech: AnswerSpeech {
    private let synthesizer = AVSpeechSynthesizer()

    private let voice: String
    private let speed: Float
    private let locale: Locale

    init(voice: String = "", speed: Float = 1, locale: Locale = .current) {
        self.voice = voice
        self.speed = speed
        self.locale = locale
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    func read(_ answer: String) {
        let utterance = AVSpeechUtterance(string: answer)
        utterance.voice = selectedVoice(for: answer)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * speed
        synthesizer.speak(utterance)
    }

    func selectedVoice(for answer: String) -> AVSpeechSynthesisVoice? {
        if !voice.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: voice) { return chosen }
        let preferred = locale.identifier(.bcp47)
        let language = Self.language(for: answer, preferred: locale)
        return AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: preferred)
    }

    static func language(for answer: String, preferred: Locale) -> String {
        let fallback = preferred.identifier(.bcp47)
        let excerpt = answer.prefix(512)
        guard excerpt.lazy.filter(\.isLetter).prefix(8).count == 8 else { return fallback }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(excerpt))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= 0.7, language != .undetermined else { return fallback }
        let detected = Locale(identifier: language.rawValue).language
        if detected.languageCode == preferred.language.languageCode, detected.script == preferred.language.script {
            return fallback
        }
        return language.rawValue
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

enum DesktopVoiceSample {
    static func message(for locale: Locale) -> String {
        switch locale.language.languageCode?.identifier {
        case "fr": "J’ai trouvé le champ de recherche en haut de la fenêtre."
        case "de": "Ich habe das Suchfeld oben im Fenster gefunden."
        case "it": "Ho trovato il campo di ricerca in alto nella finestra."
        case "es": "Encontré el campo de búsqueda en la parte superior de la ventana."
        case "pt": "Encontrei o campo de pesquisa na parte superior da janela."
        case "ru": "Поле поиска находится в верхней части окна."
        case "zh": locale.language.script?.identifier == "Hant" ? "搜尋欄位在視窗上方。" : "搜索框在窗口上方。"
        case "ja": "ウインドウの上部に検索フィールドがあります。"
        case "ko": "창 위쪽에서 검색 필드를 찾았습니다."
        default: "I found the search field near the top of this window."
        }
    }
}

struct DesktopRecording: View {
    let desktop: DesktopAsk
    let language: String

    private var draft: AskDraft { desktop.draft }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if draft.phase == .listening {
                    Image(systemName: "waveform").font(.title2).foregroundStyle(palette.textDestructive.color)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(status).font(.headline)
                Spacer()
                Button {
                    if draft.phase == .listening {
                        Task { await draft.stop() }
                    } else {
                        draft.cancel()
                    }
                } label: {
                    Label(draft.phase == .listening ? "Stop Dictation" : "Cancel", systemImage: "stop.fill")
                }
                .buttonStyle(.kit())
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("desktopAsk.stopVoice")
            }
            if !draft.text.isEmpty || !draft.partial.isEmpty {
                let partial = DictationLanguages.spaced(draft.partial, after: draft.text.last, in: language)
                let shownPartial = Text(verbatim: partial).foregroundStyle(palette.textSecondary.color)
                Text("\(Text(verbatim: draft.text))\(shownPartial)")
                    .font(.title3).lineLimit(4).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("desktopAsk.transcript")
            }
            if let grounding = desktop.talk.grounding {
                Label(grounding.subtitle, systemImage: "scope")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KitTone.cobalt.color)
                    .lineLimit(1)
                    .accessibilityIdentifier("desktopAsk.grounding")
            }
            if draft.phase == .listening, let input = desktop.audioInput {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    if let message = input.silentMessage {
                        HStack(spacing: 12) {
                            Image(systemName: "mic.slash.fill").font(.title2)
                                .foregroundStyle(KitPalette.standard.textCaution.color)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("No microphone signal").font(.headline)
                                Text(verbatim: message).foregroundStyle(palette.textSecondary.color)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(
                            KitPalette.standard.textCaution.color.opacity(0.1),
                            in: .rect(cornerRadius: KitRadius.outer)
                        )
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var status: String {
        switch draft.phase {
        case .preparing: "Preparing microphone…"
        case .listening: desktop.waitingForWake ? "Say “Hey Vetro”" : "Listening on this Mac"
        case .finishing: "Finishing dictation…"
        case .idle: ""
        }
    }
}

struct DesktopVoice: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let canListen: Bool

    var body: some View {
        let draft = desktop.draft
        let options = mac.ask.services.preferences
        if draft.missingLanguage != nil, options.speech.selected == .apple {
            DesktopLanguageRow(mac: mac, options: options)
        } else {
            HStack(spacing: 10) {
                Button {
                    desktop.beginVoice(on: mac)
                } label: {
                    Label("Dictate", systemImage: "mic.fill")
                }
                .buttonStyle(.kit())
                .disabled(!canListen)
                .accessibilityIdentifier("desktopAsk.dictate")
                if draft.missingLanguage != nil {
                    Text("Start dictation again to use Whisper Base.").foregroundStyle(palette.textSecondary.color)
                } else if let problem = draft.problem {
                    Text(problem).foregroundStyle(palette.textSecondary.color)
                }
            }
        }
    }
}

struct DesktopLanguageRow: View {
    let mac: HostSessionController
    let options: DesktopPreferences

    private var setup: DesktopLanguageSetup { options.speech.language }

    var body: some View {
        let desk = mac.ask.services.desktop
        HStack(spacing: 8) {
            switch setup.status {
            case .checking:
                ProgressView().controlSize(.small)
                Text("Checking Apple Speech…")
            case .unavailable:
                Label("Choose a supported dictation language.", systemImage: "exclamationmark.circle")
            case let .ready(name):
                Label("\(DictationLanguages.title(of: name)) is ready", systemImage: "checkmark.circle")
            case let .downloading(name, percent):
                Text(verbatim: DictationLanguages.title(of: name)).lineLimit(1)
                ProgressView(value: Double(percent), total: 100).frame(maxWidth: 96)
                Text("\(percent)%").monospacedDigit()
                Button("Cancel") { setup.cancel() }
            case let .missing(name), let .failed(name):
                let title = DictationLanguages.title(of: name)
                let failed = setup.status == .failed(name)
                Text(failed ? "Couldn’t download \(title)." : "\(title) needs a download.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(failed ? "Try Again" : "Download Language") { setup.download() }
                    .disabled(!mac.ask.isOn || desk.draft.isRecording || desk.commands.isRecording)
            }
        }
        .buttonStyle(.kit())
        .font(.callout)
        .accessibilityIdentifier("desktopAsk.language")
        .task(id: options.locale) {
            await setup.check(options.locale)
            if !Task.isCancelled { clearProblemIfReady() }
        }
        .onChange(of: setup.status) { clearProblemIfReady() }
    }

    private func clearProblemIfReady() {
        guard case let .ready(name) = setup.status else { return }
        let desk = mac.ask.services.desktop
        desk.draft.languageInstalled(name)
        desk.commands.languageInstalled(name)
    }
}

extension DictationBackendError {
    var macMessage: LocalizedStringResource {
        switch self {
        case .cancelled: ""
        case .permissionDenied: "Allow Vetro in System Settings → Privacy & Security → Microphone."
        case .unsupportedLocale: "Dictation is unavailable for this language. You can type instead."
        case let .needsDownload(name): "Download dictation for \(DictationLanguages.title(of: name))."
        case .onDeviceAssetUnavailable: "Check your speech model and language in Ask settings."
        case .audioEngineFailed: "Check your microphone in System Settings → Sound → Input."
        case .analyzerFailed, .ended: "Dictation stopped. Try again or type your request."
        }
    }
}

struct DesktopMicButton: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    @State private var held = false

    var body: some View {
        Group {
            if mac.ask.services.preferences.listening == .hold {
                Image(systemName: held ? "waveform" : "mic.fill")
                    .frame(width: 28, height: 32).contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                        guard !held else { return }
                        held = true
                        desktop.beginVoice(on: mac)
                    }.onEnded { _ in
                        held = false
                        Task { await desktop.draft.stop() }
                    })
                    .help("Hold to talk")
                    .accessibilityLabel("Hold to talk")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        if desktop.draft.isRecording {
                            Task { await desktop.draft.stop() }
                        } else {
                            desktop.beginVoice(on: mac)
                        }
                    }
            } else if mac.ask.services.preferences.listening == .conversation {
                Button {
                    desktop.toggleTalk(on: mac)
                } label: {
                    Image(systemName: desktop.talk.isOn ? "mic.slash.fill" : "mic.fill").frame(width: 28, height: 32)
                        .foregroundStyle(desktop.talk.isOn ? KitTone.cobalt.color : .primary)
                }
                .buttonStyle(.plain)
                .help(desktop.talk.isOn ? "Stop listening" : "Talk to Vetro on this Mac")
                .accessibilityLabel(desktop.talk.isOn ? "Stop listening" : "Talk")
            } else {
                Button {
                    desktop.beginVoice(on: mac)
                } label: {
                    Image(systemName: "mic.fill").frame(width: 28, height: 32)
                }
                .buttonStyle(.plain)
                .help("Dictate on this Mac")
                .accessibilityLabel("Dictate")
            }
        }
        .accessibilityIdentifier("desktopAsk.dictate")
    }
}

struct DesktopVoiceControls: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        let listener = desktop.commands
        let phrases = DesktopVoiceCommands(mac.ask.services.preferences.locale)
        if listener.isRecording {
            Button { listener.clear() } label: {
                let command = desktop.isPaused ? phrases.resume : phrases.pause
                let status = listener.phase == .preparing ? "Starting mic…" : desktop.canPause || desktop.isPaused
                    ? "Say \(command) or \(phrases.stop)" : "Say \(phrases.stop)"
                Label(status, systemImage: "mic.fill").font(.callout).foregroundStyle(palette.textDestructive.color)
            }
            .help("Stop listening for voice commands")
            .accessibilityIdentifier("desktopAsk.muteCommands")
        } else if desktop.canPause || desktop.isPaused {
            Button {
                let options = mac.ask.services.preferences
                let input = MacAudioInput(
                    uid: options.input,
                    echo: options.echo,
                    hints: phrases.vocabulary,
                    captureAudio: mac.ask.services.voiceprint.isEnabled
                )
                desktop.listenForCommands(
                    on: mac,
                    using: options.speech.backend(input, reviewCommands: phrases),
                    audio: input
                )
            } label: {
                Label(listener.problem == nil ? "Voice controls" : "Try mic again", systemImage: "mic")
                    .font(.callout)
            }
            .help(
                listener.problem
                    .map { String(localized: $0) } ?? "Listen for Pause, Resume and Stop during this step"
            )
            .accessibilityIdentifier("desktopAsk.listenForCommands")
        }
    }
}
