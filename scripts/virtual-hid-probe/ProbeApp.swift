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

    var nextStep: String {
        let rows = ProbeRow.allCases.filter { row in row.parts.contains { outcome(of: $0)?.isMeasured != true } }
        guard let row = rows.first else { return "Each row is complete. Quit the app." }
        return "Next: row \(row.rawValue). Read its text, then click its start button."
    }

    private func outcome(of part: ProbePart) -> ProbeOutcome? {
        results.first { $0.part == part }?.outcome
    }

    func save() {
        let facts = [
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "The entitlement is \(mac.hasEntitlement ? "present" : "absent"), and Accessibility is \(mac.canPostEvents ? "on" : "off")",
            arguments.gamepadWords,
            "Keyboard Setup Assistant opened: \(mac.sawKeyboardAssistant ? "yes" : "no")",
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

struct ProbeAssistantToggle: View {
    @Bindable var mac: LiveMac

    var body: some View {
        Toggle("Keyboard Setup Assistant opened", isOn: $mac.sawKeyboardAssistant)
    }
}

struct ProbeView: View {
    @Bindable var model: ProbeModel
    @State private var answer = ""

    var body: some View {
        VStack(alignment: .leading) {
            permissionLine
            HStack {
                Button("Play the sound") { model.mac.playSound() }
                Text("When you hear nothing, turn the volume up.")
            }
            ProbeFields(mac: model.mac)
            Text(largeText).font(.title3).bold()
            if model.mac.question != nil { answerLine }
            List(ProbeRow.allCases, id: \.self) { row in line(row) }
            Text("When Keyboard Setup Assistant opens, close it and click this window.")
            ProbeAssistantToggle(mac: model.mac)
            Toggle("macOS asked a permission question after the first one", isOn: $model.sawNewPermission)
            Text("Quit the app at the end. The script then prints the report, keeps it and deletes the app.")
        }
        .onChange(of: model.mac.sawKeyboardAssistant) { model.save() }
        .padding()
        .frame(minWidth: 720, minHeight: 720)
    }

    private var permissionLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack {
                Button("Permit this app to control all applications") { model.mac.askForAccessibility() }
                Text(model.mac.canPostEvents ? "The permission is on." : permissionSteps)
            }
        }
    }

    private var permissionSteps: String {
        "The permission is off. Click this button, and System Settings opens. In the list System & App Protection "
            + "Override, click the add button, choose Virtual HID Probe and choose Override System Protections."
    }

    private func line(_ row: ProbeRow) -> some View {
        VStack(alignment: .leading) {
            Text("\(row.rawValue). \(row.target.replacing("`", with: ""))").bold()
            Text(model.nextInstruction(of: row)).foregroundStyle(.secondary)
            ForEach(row.parts, id: \.self) { part in
                HStack {
                    Button(part.startTitle) { Task { await model.run(part) } }.disabled(model.isRunning)
                    Text(model.words(for: part))
                }
            }
        }
    }

    private var largeText: String {
        if model.mac.isInterrupted {
            return "Close the other window, then click this window. The app waits 60 seconds."
        }
        if let part = model.mac.question { return "Row \(part.row.rawValue): \(part.question)" }
        return model.mac.step.isEmpty ? model.nextStep : model.mac.step
    }

    private var answerLine: some View {
        HStack {
            TextField("Your answer", text: $answer).onSubmit(save)
            Button("Save", action: save).disabled(answer.isEmpty)
        }
    }

    private func save() {
        guard !answer.isEmpty else { return }
        model.mac.reply(answer)
        answer = ""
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
