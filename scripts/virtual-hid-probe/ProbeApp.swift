import SwiftUI

@MainActor
@Observable
final class ProbeModel {
    let mac: LiveMac
    private let runner: ProbeRunner
    private let arguments: ProbeArguments
    private(set) var isRunning = false
    private(set) var notes: [ProbePart: String] = [:]
    private(set) var results: [ProbeResult] = []
    var sawKeyboardAssistant = false { didSet { save() } }
    var sawNewPermission = false { didSet { save() } }

    init(arguments: ProbeArguments) {
        mac = LiveMac(permittedGamepad: arguments.gamepad)
        runner = ProbeRunner(mac: mac)
        self.arguments = arguments
        save()
    }

    func run(_ part: ProbePart) async {
        isRunning = true
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: part.row.target)
        notes[part] = await runner.run(part)
        results = runner.results
        ProcessInfo.processInfo.endActivity(activity)
        isRunning = false
        mac.finish()
        save()
    }

    func words(for part: ProbePart) -> String {
        notes[part] ?? outcome(of: part)?.words ?? "not measured"
    }

    func nextInstruction(of row: ProbeRow) -> String {
        row.parts.first { outcome(of: $0)?.isMeasured != true }?.instruction ?? "This row is complete."
    }

    private func outcome(of part: ProbePart) -> ProbeOutcome? {
        results.first { $0.part == part }?.outcome
    }

    private func save() {
        let facts = [
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "The entitlement is \(mac.hasEntitlement ? "present" : "absent"), and Accessibility is \(mac.canPostEvents ? "on" : "off")",
            arguments.gamepadWords,
            "Keyboard Setup Assistant opened: \(sawKeyboardAssistant ? "yes" : "no")",
            "macOS asked a new permission question: \(sawNewPermission ? "yes" : "no")"
        ]
        let text = ProbeReport.text(results: runner.results, control: runner.control, facts: facts)
        guard let report = arguments.report else { return }
        try? Data((text + "\n").utf8).write(to: report, options: .atomic)
    }
}

struct ProbeFields: View {
    @Bindable var mac: LiveMac
    @FocusState private var focus: ProbeField?

    var body: some View {
        HStack {
            TextField("Normal text field", text: $mac.typed).focused($focus, equals: .plain)
                .disabled(mac.wantedField != .plain)
            SecureField("Secure text field", text: $mac.hidden).focused($focus, equals: .secure)
                .disabled(mac.wantedField != .secure)
        }
        .onChange(of: mac.focusRequests) { focus = mac.wantedField }
        .onChange(of: focus) { _, field in mac.focusedField = field }
    }
}

struct ProbeView: View {
    @Bindable var model: ProbeModel
    @State private var answer = ""

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button("Permit this app to control all applications") { model.mac.askForAccessibility() }
                Button("Play the sound") { model.mac.playSound() }
                Text("When you hear nothing, turn the volume up.")
            }
            ProbeFields(mac: model.mac)
            if model.mac.isInterrupted {
                Text("Close the other window, then click this window. The app waits 60 seconds.").font(.headline)
            } else if !model.mac.step.isEmpty {
                Text(model.mac.step).font(.headline)
            }
            if let question = model.mac.question { questionLine(question) }
            List(ProbeRow.allCases, id: \.self) { row in line(row) }
            Text("When Keyboard Setup Assistant opens, close it and go back to the window of the row.")
            Toggle("Keyboard Setup Assistant opened", isOn: $model.sawKeyboardAssistant)
            Toggle("macOS asked a new permission question", isOn: $model.sawNewPermission)
            Text("Quit the app when you are ready. The script then prints the report and deletes the app.")
        }
        .padding()
        .frame(minWidth: 720, minHeight: 720)
    }

    private func line(_ row: ProbeRow) -> some View {
        VStack(alignment: .leading) {
            Text("\(row.rawValue). \(row.target)").bold()
            Text(model.nextInstruction(of: row)).foregroundStyle(.secondary)
            ForEach(row.parts, id: \.self) { part in
                HStack {
                    Button(part.startTitle) { Task { await model.run(part) } }.disabled(model.isRunning)
                    Text(model.words(for: part))
                }
            }
        }
    }

    private func questionLine(_ part: ProbePart) -> some View {
        HStack {
            TextField("Row \(part.row.rawValue): \(part.question)", text: $answer)
            Button("Save") {
                model.mac.reply(answer)
                answer = ""
            }
            .disabled(answer.isEmpty)
        }
    }
}

struct ProbeScene: App {
    @State private var model = ProbeModel(arguments: ProbeArguments(CommandLine.arguments))

    var body: some Scene {
        Window("Virtual HID Probe", id: "probe") { ProbeView(model: model) }
    }
}

@main
@MainActor
struct VirtualHidProbe {
    static func main() {
        guard let word = ProbeArguments.value(of: ProbeHolder.flag, in: CommandLine.arguments),
              let path = ProbePath(rawValue: word)
        else {
            ProbeScene.main()
            return
        }
        Task { await ProbeHolder.run(path) }
        RunLoop.main.run()
    }
}
