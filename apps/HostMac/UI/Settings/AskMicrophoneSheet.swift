import SwiftUI
import VetroLocalModel

private let palette = KitPalette.standard

struct AskSheet<Content: View>: View {
    let title: String
    var width: CGFloat = 560
    var height: CGFloat?
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: title).kitType(.question).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.kit()).keyboardShortcut(.defaultAction)
            }
            content
        }
        .kitWindow(width: width, height: height)
    }
}

struct AskMicrophoneSheet: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var languages: [String] = []

    private var desktop: DesktopAsk { mac.ask.services.desktop }

    var body: some View {
        AskSheet(title: HostFunction.askMicrophone.title) {
            KitCard {
                KitRow(title: "Microphone") {
                    DesktopMicrophonePicker(options: options).labelsHidden().fixedSize()
                }
                KitRow(title: "Language") {
                    Picker("Language", selection: Binding(
                        get: { options.language }, set: { desktop.speak($0, on: mac) }
                    )) {
                        Text("System language").tag("")
                        ForEach(availableLanguages, id: \.self) { name in
                            Text(verbatim: DictationLanguages.title(of: name)).tag(name)
                        }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(options.speech.language.busy)
                }
                if options.speech.selected == .apple {
                    DesktopLanguageRow(mac: mac, options: options).kitRowInset()
                }
            }
            DesktopPhoneMicrophoneSteps { Task { await desktop.take(.sound, on: mac) } }
        }
        .task {
            languages = await SpeechAnalyzerDictationBackend().catalog().supported.sorted()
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
}

struct DesktopPhoneMicrophoneSteps: View {
    let sound: () -> Void

    var body: some View {
        KitSectionHeader(title: "Use Your iPhone as the Microphone")
        KitCard {
            Text(
                "Lock your iPhone, stand it on its side near this Mac with its cameras toward you, and choose it "
                    + "above. macOS connects it by itself."
            )
            .fixedSize(horizontal: false, vertical: true)
            .kitRowInset()
            KitRow(
                title: "For Calls and Other Mac Apps",
                subtitle: "macOS can do this. Lock your iPhone near this Mac, then choose it as the microphone in the "
                    + "app or in System Settings."
            ) {
                Button("Open Sound Settings", action: sound).buttonStyle(.kit())
            }
        }
        KitFooter(
            text: "Both need the same Apple Account, Wi-Fi and Bluetooth. If you unlock the iPhone, it stops listening."
                + " Personal Hotspot must be off. During a session, talk to Ask on the iPhone itself."
        )
    }
}
