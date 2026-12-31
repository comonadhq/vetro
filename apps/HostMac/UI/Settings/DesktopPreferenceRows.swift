import AppKit
import AVFAudio
import SwiftUI
import UniformTypeIdentifiers
import VetroLocalModel

private let palette = KitPalette.standard

struct DesktopPreferenceRows: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var showing = false

    var body: some View {
        KitRow(
            title: "Voice, Pointer & Privacy",
            subtitle: "Choose your microphone, customize highlights and exclude apps."
        ) {
            Button("Customize…") { showing = true }.buttonStyle(.kit())
                .sheet(isPresented: $showing) {
                    DesktopPreferencesView(mac: mac, options: options)
                }
        }
    }
}

struct DesktopPreferencesView: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @Environment(\.dismiss) private var dismiss
    @State private var microphones: [DictationMicrophone] = []
    @State private var languages: [String] = []
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var sample: (any AnswerSpeech)?
    @State var tab = 0

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                DesktopMark()
                Text("Ask Vetro").kitType(.question)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Picker("Settings", selection: $tab) {
                Text("Voice").tag(0)
                Text("Pointer").tag(1)
                Text("App Access").tag(2)
                Text("Requests").tag(3)
                Text("Skills").tag(5)
                Text("History").tag(4)
            }
            .pickerStyle(.segmented).labelsHidden()
            Form {
                switch tab {
                case 0: voice
                case 1: pointer
                case 2: privacy
                case 3: requests
                case 5: DesktopSkillRows(mac: mac, skills: mac.ask.services.skills)
                default: DesktopHistoryRows(activity: options.activity)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .kitWindow(width: 535, height: max(400, min(710, (NSScreen.main?.visibleFrame.height ?? 820) - 100)))
        .task {
            microphones = DictationMicrophone.available
            voices = AVSpeechSynthesisVoice.speechVoices().sorted { $0.name < $1.name }
            languages = await SpeechAnalyzerDictationBackend().catalog().supported.sorted()
        }
        .onDisappear { sample?.stop() }
        .onChange(of: tab) { sample?.stop() }
    }

    @ViewBuilder private var voice: some View {
        Section {
            if options.speech.installed {
                Picker("Speech engine", selection: Binding(
                    get: { options.speech.selected }, set: { options.speech.select($0) }
                )) {
                    ForEach(DesktopSpeech.Engine.allCases, id: \.self) { engine in
                        Text(verbatim: engine.rawValue).tag(engine)
                    }
                }
                .disabled(mac.ask.services.desktop.draft.isRecording || mac.ask.services.desktop.commands.isRecording)
            } else {
                DisclosureGroup("Apple Speech · More Options") {
                    DesktopSpeechRows(mac: mac)
                }
            }
            Picker("Listen", selection: $options.listening) {
                ForEach(DesktopPreferences.Listening.allCases, id: \.self) { mode in
                    Text(verbatim: mode.title).tag(mode)
                }
            }
            Picker("Microphone", selection: $options.input) {
                Text("System input").tag("")
                ForEach(microphones) { mic in Text(verbatim: mic.title).tag(mic.id) }
                if !options.input.isEmpty, !microphones.contains(where: { $0.id == options.input }) {
                    Text("Disconnected").tag(options.input)
                }
            }
            Toggle("Preview requests after dictation", isOn: $options.previewSpeech)
                .help("Find a step when dictation ends. " + options.approval.promise)
            Toggle("Use names in the front window", isOn: $options.hearNames)
                .help("In a conversation, Vetro reads the names of controls to recognize them. Web pages stay out.")
            Toggle("Reduce echo with voice processing", isOn: $options.echo)
            Picker("Dictation language", selection: $options.language) {
                Text("System language").tag("")
                ForEach(availableLanguages, id: \.self) { name in
                    Text(verbatim: DictationLanguages.title(of: name)).tag(name)
                }
            }
            .disabled(options.speech.language.busy)
            .onChange(of: options.language) {
                let desk = mac.ask.services.desktop
                for draft in [desk.draft, desk.commands] {
                    if let name = draft.missingLanguage { draft.languageInstalled(name) }
                }
            }
            if options.speech.selected == .apple {
                DesktopLanguageRow(mac: mac, options: options)
            }
        } footer: {
            Text(verbatim: listeningHelp).foregroundStyle(palette.textSecondary.color)
        }
        Section {
            Text("Unlock the iPhone, keep it near this Mac and choose it above. macOS connects it through Continuity.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
        } header: {
            Text("Use an iPhone as the microphone")
        } footer: {
            Text(
                "During a session, talk to Ask on the paired phone. It hears and approves on its own screen."
            )
            .foregroundStyle(palette.textSecondary.color)
        }
        DesktopSpokenNames(options: options)
        DesktopVoiceCalibrationView(mac: mac, options: options)
        Section("Spoken replies") {
            Toggle("Speak answers automatically", isOn: $options.speakReplies)
                .help("Read control names, help and answers aloud. People nearby may hear them.")
                .onChange(of: options.speakReplies) {
                    if !options.speakReplies { mac.ask.services.desktop.stopSpeaking() }
                }
            Picker("Voice", selection: $options.voice) {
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
            .disabled(mac.ask.services.desktop.draft.isRecording || mac.ask.services.desktop.commands.isRecording)
        }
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
            "Click the mic once and talk. Vetro listens again after each step. It stops when you say “stop” or "
                + "stay quiet for 45 seconds. " + options.approval.promise
        case .continuous: "Click the mic to dictate until you stop. Switching apps or locking the Mac ends capture."
        case .wake: "Click the mic to listen for “Hey Vetro” for up to two minutes. Dictation stays on this Mac."
        case .pause: "Click the mic and speak. A pause ends dictation. Review the words before starting a request."
        case .hold: "Hold the mic or the Ask shortcut to dictate. Release to finish. Speech never approves an action."
        case .tap: "Start from the mic on the bar. Stop to edit your words. Vetro never starts listening on its own."
        }
    }

    private var pointer: some View {
        Section {
            DesktopPointerSample(options: options)
            Picker("Highlight", selection: $options.pointer) {
                ForEach(DesktopPreferences.Pointer.allCases, id: \.self) { style in
                    Text(verbatim: style.rawValue.capitalized).tag(style)
                }
            }
            Picker("Color", selection: $options.tint) {
                ForEach(DesktopPreferences.Tint.allCases, id: \.self) { tint in
                    Text(verbatim: tint.rawValue.capitalized).tag(tint)
                }
            }
            Slider(value: $options.thickness, in: 2 ... 6, step: 1) { Text("Line width") }
            Toggle("Glide between controls", isOn: $options.glide)
            Toggle("Use pointer position with the Ask shortcut", isOn: $options.pointing)
        } footer: {
            Text(
                "Point to a control, press the Ask shortcut and ask “What is this?” or “Click this”. "
                    + options.approval.promise
            )
            .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private var requests: some View {
        Section {
            Picker("After 30 seconds of inactivity", selection: $options.idleBar) {
                Text("Keep bar open").tag(DesktopPreferences.IdleBar.open)
                Text("Fold to icon").tag(DesktopPreferences.IdleBar.fold)
                Text("Hide").tag(DesktopPreferences.IdleBar.hide)
            }
            Toggle("Preview the next step automatically", isOn: $options.continuePlan)
        } footer: {
            Text(
                "Vetro looks for the next step after a verified change. After a button press it waits for "
                    + "the new controls to settle in the same window. " + options.approval.promise
            )
            .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            Toggle("Measure response time on this Mac", isOn: $options.recordTimings)
            if let last = options.timings.last, let median = options.median {
                LabeledContent("Last lookup", value: "\(last) ms")
                LabeledContent("Median of \(options.timings.count) lookups", value: "\(median) ms")
                Button("Clear Measurements") { options.clearTimings() }
            }
        } footer: {
            Text(
                "Keep the last 20 lookup times in memory until you quit. "
                    + "Turning this off clears the measurements. Requests, app names and answers are excluded."
            )
            .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private var privacy: some View {
        let link = mac.ask.services.link
        Section {
            if let front = link.front {
                LabeledContent(front.app.name) {
                    Text(verbatim: link.accessSummary)
                    Button("Disconnect") { link.disconnect() }
                }
            }
            DesktopClientView(link: link, setup: DesktopToolSetup(bundle: Bundle.main.bundlePath))
        } header: {
            Text("Local MCP apps")
        } footer: {
            Text("Start a connection from the Ask bar. Each request needs your review.")
                .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            Toggle("Offer a review for more native buttons", isOn: $options.advanced)
                .onChange(of: options.advanced) { mac.interruptAsk(.stopped) }
            Text(
                "For a named button, choose Review Press and check its effect. "
                    + "Web pages, dialogs and protected actions stay manual."
            )
            .font(.callout).foregroundStyle(palette.textSecondary.color)
        } header: {
            Text("Action review")
        }
        Section {
            accessList($options.guided, title: "Use Show Me in an App…")
        } header: {
            Text("Show Me only")
        } footer: {
            Text("Find controls and read results. Ask won’t act inside these apps on Mac or phone.")
                .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            accessList($options.blocked, title: "Exclude an App…")
        } header: {
            Text("Excluded apps")
        } footer: {
            Text("Ask skips these apps. System dialogs, known password apps and terminals remain protected.")
                .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private func accessList(_ list: Binding<[String: String]>, title: String) -> some View {
        Button(title) {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(filePath: "/Applications")
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else {
                return
            }
            mac.interruptAsk(.stopped)
            mac.ask.services.link.disconnect()
            options.guided[id] = nil
            options.blocked[id] = nil
            list.wrappedValue[id] = url.deletingPathExtension().lastPathComponent
        }
        ForEach(list.wrappedValue.keys.sorted(), id: \.self) { identifier in
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: list.wrappedValue[identifier] ?? identifier)
                    Text(verbatim: identifier).font(.caption).foregroundStyle(palette.textSecondary.color)
                }
                Spacer()
                Button("Remove") { list.wrappedValue[identifier] = nil }
            }
        }
    }
}

struct DesktopHistoryRows: View {
    let activity: DesktopActivity
    @State private var confirmClear = false

    var body: some View {
        Section {
            Picker("Keep local activity", selection: Binding(get: { activity.days }, set: activity.retain)) {
                Text("Off").tag(0)
                Text("1 day").tag(1)
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
        } footer: {
            Text("Keep up to 100 action types, times and results on this Mac. Turning this off clears the list.")
                .foregroundStyle(palette.textSecondary.color)
        }
        .onAppear { activity.prune() }
        if activity.days > 0 {
            Section {
                if activity.items.isEmpty { Text("No recent actions.").foregroundStyle(palette.textSecondary.color) }
                ForEach(activity.items) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(verbatim: item.kind.rawValue)
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(palette.textSecondary.color)
                        }
                        Spacer()
                        Text(verbatim: item.result.rawValue).foregroundStyle(palette.textSecondary.color)
                    }
                }
            } header: {
                HStack {
                    Text("Recent actions")
                    Spacer()
                    Button("Clear…") { confirmClear = true }.disabled(activity.items.isEmpty)
                }
                .confirmationDialog("Clear activity on this Mac?", isPresented: $confirmClear) {
                    Button("Clear Activity", role: .destructive) { activity.clear() }
                }
            }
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

private struct DesktopPointerSample: View {
    let options: DesktopPreferences

    var body: some View {
        let target = CGRect(x: 0, y: 0, width: 98, height: 30)
        let highlight = DesktopHighlight(
            target: target,
            visible: target.insetBy(dx: -100, dy: -100),
            style: options.pointer,
            tint: options.tint,
            thickness: options.thickness,
            label: "Press"
        )
        Text("Preview")
            .font(.body.weight(.medium))
            .frame(width: target.width, height: target.height)
            .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.small))
            .overlay {
                highlight.frame(width: highlight.frame.width, height: highlight.frame.height)
                    .offset(y: target.midY - highlight.frame.midY)
            }
            .padding(.top, 20)
            .frame(maxWidth: .infinity, minHeight: 88)
            .accessibilityLabel("Highlight preview")
    }
}
