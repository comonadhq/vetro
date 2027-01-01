import SwiftUI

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
