import AgentHook
import Foundation
import Synchronization
import Testing
@testable import VetroHost

final class AgentAnswers: Sendable {
    private let answers = Mutex<[AgentHookAnswer]>([])

    var all: [AgentHookAnswer] {
        answers.withLock { $0 }
    }

    @Sendable
    func take(_ answer: AgentHookAnswer) -> Bool {
        answers.withLock { $0.append(answer) }
        return true
    }
}

@Suite("Vetro changes the settings file of the agent only as it showed")
@MainActor
struct HostAgentHookSettingsTests {
    private let made = MadeFolders()
    private let files = HostAgentHookFiles(helper: "/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk")

    @Test("The Mac shows exactly the text that it adds [control:host-agent-change]")
    func macShowsWhatItAdds() throws {
        let file = try makeFile("{\n  \"model\": \"opus\"\n}\n")
        let change = try files.turningOn(in: file)

        #expect(change.removedText.isEmpty)
        #expect(change.addedText == """
        ,
          "hooks": {
            "PermissionRequest": [
              { "matcher": "Bash|Monitor", "hooks": [{ "type": "command", \
        "command": "/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk", "args": [], "timeout": 150 }] }
            ]
          }
        """)
        try files.write(change)
        #expect(try Data(contentsOf: file) == change.after.data)
        #expect(files.isOn(in: file))
    }

    @Test("The Mac shows the complete old entry and the complete new entry [control:host-agent-replace]")
    func macShowsBothEntries() throws {
        let old = HostAgentHookFiles(helper: "/Users/a/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk")
        let file = try makeFile("{}")
        try old.write(old.turningOn(in: file))

        let moved = try files.turningOn(in: file)
        #expect(moved.removedText.contains("\"command\": \"\(old.helper)\", \"args\": [], \"timeout\": 150"))
        #expect(moved.addedText.contains("\"command\": \"\(files.helper)\", \"args\": [], \"timeout\": 150"))
        #expect(!moved.isInTheFile)

        try files.write(moved)
        let same = try files.turningOn(in: file)
        #expect(same.isInTheFile)
        #expect(same.addedText == moved.addedText)
    }

    @Test("A problem with one file goes away when the setup of another file works [control:host-agent-old-problem]")
    func oldProblemGoesAway() throws {
        let file = try makeFile("{}")
        let other = made.main.appending(path: "other.json")
        try Data("{} // note".utf8).write(to: other)
        let host = makeHost()
        defer { host.turnOffAgentHook() }

        host.previewAgentHook(in: file)
        host.previewAgentHook(in: other)
        #expect(host.agentHook.problem == .settingsNotReadable)
        host.leaveAgentHookSetup()
        #expect(host.agentHook.problem == nil)

        host.previewAgentHook(in: file)
        host.previewAgentHook(in: other)
        #expect(host.agentHook.problem == .settingsNotReadable)
        try host.turnOnAgentHook(#require(host.agentHook.change))

        #expect(host.agentHook.problem == nil)
        #expect(host.agentHook.status == .answers(file))
    }

    @Test("Only Turn On keeps the choice about alerts, and a refused file changes nothing [control:host-agent-alerts]")
    func onlyTurnOnKeepsTheAlertChoice() throws {
        let services = HostAgentHookServices.temporary()
        let host = makeHost(services)
        defer { host.turnOffAgentHook() }
        host.alerts = HostAlertState(services: HostAlertServices(
            settings: HostAlertSettings(),
            sender: AlertRecorder()
        ))

        host.previewAgentHook()
        host.leaveAgentHookSetup()
        #expect(!host.alerts.isOn)

        host.previewAgentHook()
        let change = try #require(host.agentHook.change)
        try FileManager.default.createDirectory(
            at: change.file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{\"changed\": true}".utf8).write(to: change.file)
        host.turnOnAgentHook(change, alertsPhone: true)
        #expect(host.agentHook.problem != nil)
        #expect(!host.alerts.isOn)

        host.previewAgentHook()
        try host.turnOnAgentHook(#require(host.agentHook.change), alertsPhone: true)
        #expect(host.agentHook.problem == nil)
        #expect(host.alerts.isOn)
    }

    @Test("When the usual file is not readable, the person can choose another folder [control:host-agent-other-folder]")
    func otherFolderStaysInReach() throws {
        let services = HostAgentHookServices.temporary()
        let usual = services.usualFile
        try FileManager.default.createDirectory(
            at: usual.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{} // note".utf8).write(to: usual)
        let host = makeHost(services)

        host.previewAgentHook()
        #expect(host.agentHook.change == nil)
        #expect(host.agentHook.needsOtherFolder)

        try host.previewAgentHook(in: makeFile("{}"))
        #expect(host.agentHook.change != nil)
        #expect(!host.agentHook.needsOtherFolder)
        host.leaveAgentHookSetup()
        #expect(!host.agentHook.needsOtherFolder)
    }

    @Test("A hook of the person beside the hook of Vetro stays after Turn Off [control:host-agent-mixed-group]")
    func turnOffLeavesOnlyTheOtherHook() throws {
        let file = try makeFile("{}")
        let host = makeHost()
        host.previewAgentHook(in: file)
        try host.turnOnAgentHook(#require(host.agentHook.change))
        let text = try String(contentsOf: file, encoding: .utf8)
        let mixed = text.replacingOccurrences(of: "\"hooks\": [{", with: "\"hooks\": [{ \"command\": \"say done\" }, {")
        try Data(mixed.utf8).write(to: file)

        host.stopAgentHook()
        host.startAgentHookIfOn()
        #expect(host.agentHook.status == .answers(file))
        host.turnOffAgentHook()

        let rest = try String(contentsOf: file, encoding: .utf8)
        #expect(host.agentHook.status == .off)
        #expect(rest.contains("say done") && !rest.contains("VetroAsk"))
    }

    @Test("When its entry stays in the file, the Mac says so and can turn off again [control:host-agent-entry-left]")
    func entryThatStaysIsNotForgotten() throws {
        let file = try makeFile("{}")
        let services = HostAgentHookServices.temporary()
        let host = makeHost(services)
        host.previewAgentHook(in: file)
        try host.turnOnAgentHook(#require(host.agentHook.change))
        let entry = try Data(contentsOf: file)

        try (entry + Data("// note".utf8)).write(to: file)
        host.turnOffAgentHook()
        #expect(host.agentHook.status == .entryLeft(file))
        #expect(host.agentHook.problem == .entryLeft)
        #expect(host.agentHook.server == nil)
        #expect(makeHost(services).agentHook.server == nil)

        try entry.write(to: file)
        host.turnOffAgentHook()
        #expect(host.agentHook.status == .off)
        #expect(host.agentHook.problem == nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "{}")
    }

    @Test("The file keeps its mode and its link [control:host-agent-file]")
    func fileKeepsModeAndLink() throws {
        let file = try makeFile("{}")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let link = made.main.appending(path: "link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

        try files.write(files.turningOn(in: link))

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == file.path)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o640)
        #expect(files.isOn(in: file))
    }

    @Test("A file that changed after the preview is not written [control:host-agent-stale]")
    func changedFileIsNotWritten() throws {
        let file = try makeFile("{}")
        let change = try files.turningOn(in: file)
        try Data("{ \"new\": 1 }".utf8).write(to: file)

        #expect(throws: AgentHookProblem.settingsChanged) { try files.write(change) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{ \"new\": 1 }")
    }

    @Test("A new start of the app serves again, or says that the entry is gone [control:host-agent-restart]")
    func newStartServesAgain() throws {
        let file = try makeFile("{}")
        try files.write(files.turningOn(in: file))
        let state = HostAgentHookServices.temporary()
        state.settings.save(file)

        let first = makeHost(state)
        #expect(first.agentHook.status == .answers(file))
        #expect(first.agentHook.problem == nil)
        let second = makeHost(state)
        #expect(second.agentHook.problem == .socketNotOpen)
        #expect(second.agentHook.status == .doesNotAnswer(file))
        first.stopAgentHook()
        second.startAgentHookIfOn()
        #expect(second.agentHook.problem == nil)
        #expect(second.agentHook.status == .answers(file))
        second.stopAgentHook()

        try Data("{}".utf8).write(to: file)
        let third = makeHost(state)
        #expect(third.agentHook.problem == .entryMissing)
        #expect(third.agentHook.status == .doesNotAnswer(file))
    }

    @Test("Only refusals in a row pause, and the pause ends after 10 minutes [control:host-agent-pause-time]")
    func refusalsInARowPause() {
        let start = ContinuousClock.now
        var pause = AgentHookPause()
        for isRefusal in [true, true, false, true, true] {
            pause.note(isRefusal: isRefusal, at: start)
            #expect(!pause.isActive(at: start))
        }
        pause.note(isRefusal: true, at: start)

        #expect(pause.isActive(at: start + .seconds(600) - .nanoseconds(1)))
        #expect(!pause.isActive(at: start + .seconds(600)))
    }

    @Test("A Mac that never uses the agent makes no folder for it [control:host-agent-no-folder]")
    func unusedAgentMakesNoFolder() {
        let services = HostAgentHookServices.temporary()
        let host = makeHost(services)

        #expect(host.agentHook.status == .off)
        #expect(!FileManager.default.fileExists(atPath: services.folder.path(percentEncoded: false)))
    }

    private func makeHost(_ services: HostAgentHookServices = .temporary()) -> HostSessionController {
        made.add(services.folder)
        return makeRemoteSetupHost(hostTailnet: nil, agentHookServices: services)
    }

    private func makeFile(_ text: String) throws -> URL {
        try FileManager.default.createDirectory(at: made.main, withIntermediateDirectories: true)
        let file = made.main.appending(path: "settings.json")
        try Data(text.utf8).write(to: file)
        return file
    }
}

extension HostAgentHookServices {
    var folder: URL {
        usualFile.deletingLastPathComponent().deletingLastPathComponent()
    }
}
