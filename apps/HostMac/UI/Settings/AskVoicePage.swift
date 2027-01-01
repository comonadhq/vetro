import AVFAudio
import SwiftUI

private let palette = KitPalette.standard

struct AskVoicePage: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var sample: (any AnswerSpeech)?

    private var desktop: DesktopAsk { mac.ask.services.desktop }

    var body: some View {
        Group {
            KitSectionHeader(title: "Listening")
            KitCard { listening }
            KitFooter(text: listeningHelp)
            KitSectionHeader(title: "Speech Engine")
            KitCard {
                engine
                DesktopSpeechRow(mac: mac)
            }
            KitSectionHeader(title: "Spoken Replies")
            KitCard { replies }
            KitSectionHeader(title: "Words That Vetro Hears Wrong")
            KitCard {
                DesktopSpokenNames(options: options).kitRowInset()
                DesktopPhraseRows(mac: mac, options: options).kitRowInset()
            }
            KitSectionHeader(title: "Your Voice")
            KitCard { DesktopVoiceprintRows(mac: mac).kitRowInset() }
        }
        .task { voices = AVSpeechSynthesisVoice.speechVoices().sorted { $0.name < $1.name } }
        .onDisappear { sample?.stop() }
    }

    @ViewBuilder private var listening: some View {
        KitRow(title: "Listen") {
            Picker("Listen", selection: $options.listening) {
                ForEach(DesktopPreferences.Listening.allCases, id: \.self) { mode in
                    Text(verbatim: mode.title).tag(mode)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize().disabled(desktop.isListening)
        }
        AskSwitchRow(
            title: "Preview Requests After Dictation",
            line: "Vetro looks for the step when your dictation ends.",
            isOn: $options.previewSpeech
        )
        AskSwitchRow(
            title: "Use Names in the Front Window",
            line: "In a conversation, Vetro reads the names of controls to recognize them. Web pages stay out.",
            isOn: $options.hearNames
        )
        AskSwitchRow(
            title: "Reduce Echo With Voice Processing",
            line: "With a microphone of this Mac, Vetro hears less of the sound that the Mac plays.",
            isOn: $options.echo
        )
    }

    private var engine: some View {
        KitRow(title: "Speech Engine", subtitle: "Both engines run on this Mac.") {
            Picker("Speech Engine", selection: Binding(
                get: { options.speech.selected }, set: { desktop.use($0, on: mac) }
            )) {
                ForEach(DesktopSpeech.Engine.allCases, id: \.self) { engine in
                    Text(verbatim: engine.rawValue).tag(engine)
                        .disabled(engine == .whisper && !options.speech.installed)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize().disabled(desktop.isListening || options.speech.busy)
        }
    }

    @ViewBuilder private var replies: some View {
        AskSwitchRow(
            title: "Speak Answers",
            line: "Reads control names, help and answers aloud. People nearby may hear them.",
            isOn: Binding(get: { options.speakReplies }, set: {
                options.speakReplies = $0
                if !$0 { desktop.stopSpeaking() }
            })
        )
        KitRow(title: "Voice of the Answers") {
            Picker("Voice of the Answers", selection: $options.voice) {
                Text("Automatic · Match answer language").tag("")
                if !options.voice.isEmpty, !voices.contains(where: { $0.identifier == options.voice }) {
                    Text("Voice unavailable · Using automatic").tag(options.voice)
                }
                ForEach(voices, id: \.identifier) { voice in
                    Text(verbatim: "\(voice.name) · \(voice.language)").tag(voice.identifier)
                }
            }
            .labelsHidden().pickerStyle(.menu).frame(maxWidth: 260)
        }
        KitRow(title: "Speed") {
            Slider(value: $options.speed, in: 0.6 ... 1.5, step: 0.05) { Text("Speed") }
                .labelsHidden().frame(width: 160)
            Button("Preview Voice", action: previewVoice).buttonStyle(.kit()).disabled(desktop.isListening)
        }
    }

    private func previewVoice() {
        sample?.stop()
        sample = options.synthesizer()
        let language = voices.first { $0.identifier == options.voice }?.language
        sample?.read(DesktopVoiceSample.message(for: language.map { Locale(identifier: $0) } ?? options.locale))
    }

    private var listeningHelp: String {
        switch options.listening {
        case .conversation:
            "Click the microphone once and talk. Vetro listens again after each step. It stops when you say “stop” "
                + "or stay quiet for 45 seconds. " + options.approval.promise
        case .continuous: "Click the microphone to dictate until you stop. A different app or a lock ends it."
        case .wake: "Click the microphone to wait for “Hey Vetro” for up to 2 minutes. Your speech stays on this Mac."
        case .pause: "Click the microphone and speak. A pause ends it. Check the words before you start a request."
        case .hold: "Hold the microphone or the key to talk. Let go to finish. " + options.approval.promise
        case .tap: "Click the microphone to start and to stop. Then edit your words. Vetro never starts by itself."
        }
    }
}

struct DesktopSpokenNames: View {
    let options: DesktopPreferences
    @State private var heard = ""
    @State private var name = ""

    private var key: String { heard.trimmingCharacters(in: .whitespaces).lowercased() }
    private var correction: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        DisclosureGroup("Your Corrections (\(options.spokenNames.count))") {
            Text("Correct an app or control name in a spoken command. Vetro leaves text for fields unchanged.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
            LabeledContent("Heard") {
                TextField("Heard", text: $heard, prompt: Text("cal ender")).labelsHidden().frame(width: 260)
            }
            LabeledContent("Use") {
                TextField("Use", text: $name, prompt: Text("Calendar")).labelsHidden().frame(width: 260)
            }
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
