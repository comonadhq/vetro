import AVFAudio
import SwiftUI
import VetroLocalModel

private let palette = KitPalette.standard

struct DesktopVoiceRows: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var languages: [String] = []
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var sample: (any AnswerSpeech)?
    @State var showsAdvanced = false

    private var desktop: DesktopAsk { mac.ask.services.desktop }
    private var shortcut: DesktopShortcut { mac.ask.services.shortcut }

    var body: some View {
        everyday
        DesktopPhoneMicrophoneSteps { Task { await desktop.take(.sound, on: mac) } }
        Section {
            DisclosureGroup("Advanced", isExpanded: $showsAdvanced) {
                engine
                listening
                answers
                DesktopSpokenNames(options: options)
                DesktopVoiceCalibrationView(mac: mac, options: options)
            }
        }
        .task {
            voices = AVSpeechSynthesisVoice.speechVoices().sorted { $0.name < $1.name }
            languages = await SpeechAnalyzerDictationBackend().catalog().supported.sorted()
        }
        .onDisappear { sample?.stop() }
    }

    private var everyday: some View {
        Section {
            DesktopMicrophonePicker(options: options)
            Picker("Language", selection: Binding(
                get: { options.language }, set: { desktop.speak($0, on: mac) }
            )) {
                Text("System language").tag("")
                ForEach(availableLanguages, id: \.self) { name in
                    Text(verbatim: DictationLanguages.title(of: name)).tag(name)
                }
            }
            .disabled(options.speech.language.busy)
            if options.speech.selected == .apple { DesktopLanguageRow(mac: mac, options: options) }
            Picker("Key", selection: Binding(
                get: { shortcut.selection }, set: { shortcut.select($0, on: mac) }
            )) {
                ForEach(DesktopShortcut.Key.choices, id: \.self) { Text(verbatim: $0.title).tag($0) }
            }
            if shortcut.unavailable {
                Text("Another app uses this key. Choose another.").foregroundStyle(palette.textCaution.color)
            }
            Toggle("Speak answers", isOn: $options.speakReplies)
                .help("Read control names, help and answers aloud. People nearby may hear them.")
                .onChange(of: options.speakReplies) {
                    if !options.speakReplies { desktop.stopSpeaking() }
                }
        } footer: {
            Text(verbatim: listeningHelp).foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private var engine: some View {
        if options.speech.installed {
            Picker("Speech engine", selection: Binding(
                get: { options.speech.selected }, set: { desktop.use($0, on: mac) }
            )) {
                ForEach(DesktopSpeech.Engine.allCases, id: \.self) { engine in
                    Text(verbatim: engine.rawValue).tag(engine)
                }
            }
            .disabled(desktop.isListening)
        } else {
            LabeledContent("Speech engine", value: DesktopSpeech.Engine.apple.rawValue)
        }
        DesktopSpeechRows(mac: mac)
    }

    @ViewBuilder private var listening: some View {
        Picker("Listen", selection: $options.listening) {
            ForEach(DesktopPreferences.Listening.allCases, id: \.self) { mode in
                Text(verbatim: mode.title).tag(mode)
            }
        }
        .disabled(desktop.isListening)
        Toggle("Preview requests after dictation", isOn: $options.previewSpeech)
            .help("Find a step when dictation ends. " + options.approval.promise)
        Toggle("Use names in the front window", isOn: $options.hearNames)
            .help("In a conversation, Vetro reads the names of controls to recognize them. Web pages stay out.")
        Toggle("Reduce echo with voice processing", isOn: $options.echo)
    }

    @ViewBuilder private var answers: some View {
        Picker("Voice of the answers", selection: $options.voice) {
            Text("Automatic · Match answer language").tag("")
            if !options.voice.isEmpty, !voices.contains(where: { $0.identifier == options.voice }) {
                Text("Voice unavailable · Using automatic").tag(options.voice)
            }
            ForEach(voices, id: \.identifier) { voice in
                Text(verbatim: "\(voice.name) · \(voice.language)").tag(voice.identifier)
            }
        }
        Slider(value: $options.speed, in: 0.6 ... 1.5, step: 0.05) { Text("Speed") }
        Button("Preview Voice") {
            sample?.stop()
            sample = options.synthesizer()
            let language = voices.first { $0.identifier == options.voice }?.language
            sample?.read(DesktopVoiceSample.message(for: language.map { Locale(identifier: $0) } ?? options.locale))
        }
        .disabled(desktop.isListening)
    }

    private var availableLanguages: [String] {
        guard options.speech.selected == .whisper else {
            if options.language.isEmpty || languages.contains(options.language) { return languages }
            return [options.language] + languages
        }
        var choices = OfflineSpeech.languages
        if !options.language.isEmpty { choices.insert(options.language) }
        return choices.sorted { DictationLanguages.title(of: $0) < DictationLanguages.title(of: $1) }
    }

    private var listeningHelp: String {
        switch options.listening {
        case .conversation:
            "Click the microphone one time and talk. Vetro listens again after each step. It stops when you say “stop” "
                + "or stay quiet for 45 seconds. " + options.approval.promise
        case .continuous: "Click the microphone to dictate until you stop. A different app or a lock ends it."
        case .wake: "Click the microphone to wait for “Hey Vetro” for up to 2 minutes. Your speech stays on this Mac."
        case .pause: "Click the microphone and speak. A pause ends it. Check the words before you start a request."
        case .hold: "Hold the microphone or the key to talk. Let go to finish. A voice never approves a step."
        case .tap: "Click the microphone to start and to stop. Then edit your words. Vetro never starts by itself."
        }
    }
}

private struct DesktopSpokenNames: View {
    let options: DesktopPreferences
    @State private var heard = ""
    @State private var name = ""

    private var key: String { heard.trimmingCharacters(in: .whitespaces).lowercased() }
    private var correction: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        DisclosureGroup("Speech corrections (\(options.spokenNames.count))") {
            Text("Correct an app or control name in a spoken command. Vetro leaves text for fields unchanged.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
            TextField("Heard", text: $heard, prompt: Text("cal ender"))
            TextField("Use", text: $name, prompt: Text("Calendar"))
            Button(options.spokenNames[key] == nil ? "Add Name" : "Update Name") {
                options.spokenNames[key] = correction
                heard = ""
                name = ""
            }
            .disabled(
                !DesktopPreferences.validName(key) || !DesktopPreferences.validName(correction) ||
                    (options.spokenNames[key] == nil && options.spokenNames.count >= 30)
            )
            ForEach(options.spokenNames.keys.sorted(), id: \.self) { item in
                HStack {
                    Text(verbatim: item + " → " + (options.spokenNames[item] ?? ""))
                    Spacer()
                    Button("Remove") { options.spokenNames[item] = nil }
                        .accessibilityLabel("Remove correction for \(item)")
                }
            }
        }
    }
}
