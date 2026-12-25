import SwiftUI

@MainActor
@Observable
final class ProbeModel {
    let mac: LiveMac
    private let runner: ProbeRunner
    private let report: URL?
    private(set) var isRunning = false
    private(set) var refusals: [ProbeRow: String] = [:]
    private(set) var results: [ProbeResult] = []
    var sawKeyboardAssistant = false { didSet { save() } }
    var sawNewPermission = false { didSet { save() } }

    init(arguments: ProbeArguments) {
        mac = LiveMac(permittedGamepad: arguments.gamepad)
        runner = ProbeRunner(mac: mac)
        report = arguments.report
        save()
    }

    func run(_ row: ProbeRow) async {
        isRunning = true
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: row.target)
        refusals[row] = await runner.run(row)
        results = runner.results
        ProcessInfo.processInfo.endActivity(activity)
        isRunning = false
        mac.step = ""
        save()
    }

    func outcomes(of row: ProbeRow) -> String {
        results.filter { $0.row == row }.map { "\($0.path.rawValue): \($0.outcome)" }.joined(separator: "\n")
    }

    private func save() {
        let facts = [
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "The entitlement is \(mac.hasEntitlement ? "present" : "absent"), and Accessibility is \(mac.canPostEvents ? "on" : "off")",
            "Keyboard Setup Assistant opened: \(sawKeyboardAssistant ? "yes" : "no")",
            "macOS asked a new permission question: \(sawNewPermission ? "yes" : "no")"
        ]
        let text = ProbeReport.text(results: runner.results, control: runner.control, facts: facts)
        guard let report else { return }
        try? Data((text + "\n").utf8).write(to: report, options: .atomic)
    }
}

struct ProbeFields: View {
    @Bindable var mac: LiveMac
    @FocusState private var focus: ProbeField?

    var body: some View {
        HStack {
            TextField("Normal text field", text: $mac.typed).focused($focus, equals: .plain)
            SecureField("Secure text field", text: $mac.hidden).focused($focus, equals: .secure)
        }
        .onChange(of: mac.field) { _, field in focus = field }
    }
}

struct ProbeView: View {
    @Bindable var model: ProbeModel
    @State private var answer = ""

    var body: some View {
        VStack(alignment: .leading) {
            ProbeFields(mac: model.mac)
            Button("Permit this app to control all applications") { model.mac.askForAccessibility() }
            if !model.mac.step.isEmpty { Text(model.mac.step).font(.headline) }
            if let question = model.mac.question { questionLine(question) }
            List(ProbeRow.allCases, id: \.self) { row in line(row) }
            Toggle("Keyboard Setup Assistant opened", isOn: $model.sawKeyboardAssistant)
            Toggle("macOS asked a new permission question", isOn: $model.sawNewPermission)
            Text("Quit the app when you are ready. The script then prints the report and deletes the app.")
        }
        .padding()
        .frame(minWidth: 640, minHeight: 720)
        .onChange(of: model.isRunning) { _, isRunning in
            if !isRunning { model.mac.field = nil }
        }
    }

    private func line(_ row: ProbeRow) -> some View {
        HStack(alignment: .top) {
            Button("Run") { Task { await model.run(row) } }.disabled(model.isRunning)
            VStack(alignment: .leading) {
                Text("\(row.rawValue). \(row.target)").bold()
                Text(row.instruction).foregroundStyle(.secondary)
                Text(model.refusals[row] ?? model.outcomes(of: row))
            }
        }
    }

    private func questionLine(_ question: ProbeQuestion) -> some View {
        HStack {
            TextField("Row \(question.row.rawValue): what did you see after \(question.path.rawValue)?", text: $answer)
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
