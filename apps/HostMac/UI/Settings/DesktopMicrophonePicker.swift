import SwiftUI

private let palette = KitPalette.standard

@MainActor
@Observable
final class MicrophoneList {
    private let options: DesktopPreferences
    private(set) var choices: MicrophoneChoices

    init(_ options: DesktopPreferences) {
        self.options = options
        choices = options.microphoneChoices
    }

    func follow() async {
        choices = options.microphoneChoices
        for await _ in options.microphones.changes() { choices = options.microphoneChoices }
    }
}

struct DesktopMicrophonePicker: View {
    let options: DesktopPreferences
    @State private var list: MicrophoneList

    init(options: DesktopPreferences) {
        self.options = options
        _list = State(initialValue: MicrophoneList(options))
    }

    var body: some View {
        let shown = list.choices
        Picker("Microphone", selection: Binding(
            get: { options.input },
            set: { options.choose(microphone: $0) }
        )) {
            Text(verbatim: shown.automaticTitle).tag("")
            ForEach(shown.mac) { Text(verbatim: $0.name).tag($0.id) }
            if !shown.phones.isEmpty {
                Section("Your iPhone, while it is locked and near") {
                    ForEach(shown.phones) { Text(verbatim: $0.name).tag($0.id) }
                }
            }
            if let missing = shown.missing { Text(verbatim: missing.title).tag(missing.id) }
        }
        .task(id: options.input) { await list.follow() }
    }
}

struct DesktopPhoneMicrophoneSteps: View {
    let sound: () -> Void

    var body: some View {
        Section {
            Text(
                "Lock your iPhone, stand it on its side near this Mac with its cameras toward you, and choose it "
                    + "above. macOS connects it by itself."
            )
        } header: {
            Text("Use your iPhone as the microphone")
        } footer: {
            Text(
                "Both need the same Apple Account, Wi-Fi and Bluetooth. If you unlock the iPhone, it stops listening. "
                    + "Personal Hotspot must be off. During a session, talk to Ask on the iPhone itself."
            )
            .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("For calls and other Mac apps")
                    Text(
                        "macOS can do this. Lock your iPhone near this Mac, then choose it as the microphone in the "
                            + "app or in System Settings."
                    )
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
                }
                Spacer(minLength: 12)
                Button("Open Sound Settings", action: sound)
            }
        }
    }
}
