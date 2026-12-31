import AgentHook
import AppKit
import CoreAudio
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import VetroHost

extension DesktopAskTests {
    @Test("The app list adds one reviewed launch, skips protected apps and keeps a running app only once")
    func appList() async throws {
        let calendar = try #require(InstalledMacApp.lookup("Calendar").first)
        let calculator = try #require(InstalledMacApp.lookup("Calculator").first)
        let identifiers = [calendar.bundleID, calculator.bundleID, "com.apple.Terminal", "com.apple.TextEdit"]
        let catalog = await InstalledMacApp.catalog { identifiers.contains($0) }
        #expect(catalog.contains(calculator))
        #expect(catalog.contains(calendar))
        #expect(!catalog.contains { $0.bundleID == "com.apple.Terminal" || !identifiers.contains($0.bundleID) })
        let process = OpenAppProcess(
            processID: 6142,
            launchDate: Date(),
            name: calendar.name,
            bundleID: calendar.bundleID,
            bundlePath: calendar.url.path
        )
        let apps = DesktopApplications(
            running: { [process] },
            activate: { _, _ in false },
            isFrontmost: { _ in true },
            opening: AppOpening(
                lookup: InstalledMacApp.lookup,
                unchanged: { _ in false },
                open: { _, _ in Issue.record("The picker cannot launch an app") }
            )
        )
        let mac = try makeMac(applications: apps)
        mac.turnAsk(true)
        let current = try #require(front.front)
        let targets = apps.launchChoices(in: catalog, from: current)
        #expect(!targets.contains(.installed(calendar)))
        #expect(apps.suggestedDraft(for: .installed(calendar), from: current, keeping: "") == nil)
        let target = try #require(targets.first { $0.identifier == calculator.bundleID })
        let next = try #require(apps.suggestedDraft(for: target, from: current, keeping: "Add 2 and 2"))
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = next
        await desktop.find(on: mac)
        #expect(desktop.phase == .bringForward(.installed(calculator)))
        #expect(desktop.remaining.count == 5 && windows.pressed.isEmpty)
        #expect(desktop.remaining.first?.value == "Press All Clear in Calculator")
        let view = DesktopAppList(
            apps: [.running(process)] + targets,
            loading: false,
            error: nil,
            current: "Notes",
            windows: {},
            select: { _ in }
        )
        try setupScreen(view, "apps", ["Choose an app", "Calendar", "Calculator", "Switch", "Open"])
    }

    @Test("Client setup previews one entry, checks for changes and removes only that entry")
    func clientSetup() async throws {
        let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        let setup = DesktopToolSetup(bundle: "/Applications/Vetro for Mac.app")
        for client in DesktopClient.allCases {
            let destination = home.appending(path: client.location)
            let file = DesktopClientFile(client: client, home: home, helper: setup.path)
            let add = try await file.preview()
            #expect(add.adding)
            #expect(!files.fileExists(atPath: destination.path))
            if client == .codex {
                let view = DesktopClientView(link: DesktopLink(), setup: setup, home: home, plan: add)
                    .padding(20).frame(width: 410)
                try setupScreen(view, "client", ["Codex", "Add Vetro", "Cancel"])
            }
            try await add.apply()
            let mode = try files.attributesOfItem(atPath: destination.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            await #expect(throws: DesktopClient.Problem.changed) { try await add.apply() }
            let remove = try await file.preview()
            #expect(!remove.adding)
            let first = try Data(contentsOf: destination)
            let external = first + Data("\n".utf8)
            try external.write(to: destination)
            await #expect(throws: DesktopClient.Problem.changed) { try await remove.apply() }
            #expect(try Data(contentsOf: destination) == external)
            try await file.preview().apply()
            #expect(try await file.preview().adding)
            #expect(try !String(contentsOf: destination, encoding: .utf8).contains(setup.path))
        }
    }

    @Test("A link in the client path or a shared file stops the edit")
    func clientLinks() async throws {
        let home = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let files = FileManager.default
        let destination = home.appending(path: DesktopClient.cursor.location)
        let parent = destination.deletingLastPathComponent()
        let other = home.appending(path: "another")
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        let file = DesktopClientFile(
            client: .cursor, home: home, helper: DesktopToolSetup(bundle: "/Applications/Vetro for Mac.app").path
        )
        let add = try await file.preview()
        try files.createSymbolicLink(at: parent, withDestinationURL: other)
        await #expect(throws: DesktopClient.Problem.unsupported) { try await add.apply() }
        #expect(try files.contentsOfDirectory(atPath: other.path).isEmpty)
        try files.removeItem(at: parent)
        try files.createDirectory(at: parent, withIntermediateDirectories: false)
        let source = other.appending(path: "test")
        try Data("{}".utf8).write(to: source)
        try files.createSymbolicLink(at: destination, withDestinationURL: source)
        await #expect(throws: DesktopClient.Problem.unsupported) { try await file.preview() }
        try files.removeItem(at: destination)
        try files.linkItem(at: source, to: destination)
        await #expect(throws: DesktopClient.Problem.unsupported) { try await file.preview() }
        #expect(try Data(contentsOf: source) == Data("{}".utf8))
    }

    @Test("Early preparation persists but never starts a sample when Ask is off or set to exact names")
    func prepareAtStartup() throws {
        let name = "Vetro.EarlyPrepare.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let assistant = AskAssistant(defaults: defaults)
        #expect(!assistant.preparesOnStart)
        assistant.setPreparingOnStart(true)
        #expect(assistant.sample == .idle)
        let next = AskAssistant(defaults: defaults)
        #expect(next.preparesOnStart)
        next.setActive(true)
        #expect(next.sample == .idle)
        next.setActive(false)
        #expect(next.sample == .idle)
    }

    @Test("Automatic checks respect opt-in and stop when Ask is off")
    func modelCheckSchedule() async throws {
        let calls = Mutex(0)
        let monitor = DesktopModelUpdates(defaults: nil) {
            calls.withLock { $0 += 1 }
            return nil
        }
        monitor.monitor(true)
        #expect(!monitor.automatic && !monitor.checking)
        monitor.enable(true)
        for _ in 0 ..< 100 {
            if calls.withLock({ $0 }) > 0, !monitor.checking { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(calls.withLock { $0 } == 1)
        #expect(monitor.message.contains("Up to date"))
        monitor.monitor(false)
        monitor.checkNow()
        #expect(!monitor.checking)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test("Speech is optional, listening stays off in settings and an unavailable engine cannot be selected")
    func speechPreferences() throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let options = mac.ask.services.preferences
        options.speech.select(.whisper)
        #expect(options.speech.selected == .apple)
        try setupScreen(
            DesktopPreferencesView(mac: mac, options: options),
            "speech",
            ["Listen", "Microphone", "Dictation language"]
        )
        let view = KitCard { DesktopModelRows(assistant: mac.ask.services.assistant) }.padding(18).frame(width: 520)
        try setupScreen(view, "updates", ["Check Now", "Model Updates"])
        #expect(!mac.ask.services.desktop.draft.isRecording)
        #expect(!mac.ask.services.desktop.commands.isRecording)
        #expect(!mac.ask.services.link.connected)
    }

    private func setupScreen(_ view: some View, _ name: String, _ expected: [String]) throws {
        let text = try visibleText(of: view, expecting: expected)
        #expect(text.showsAll, "\(text)")
        guard let path = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let root = URL(filePath: path, directoryHint: .isDirectory)
        for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let data = try hostPNG(of: view, in: appearance)
            try data.write(to: root.appending(path: "mac-\(name)-\(theme).png"))
        }
    }
}

extension DesktopAskTests {
    @Test("Speech retains the first syllable, ignores short clicks and finalizes after a pause or release")
    func phraseBoundaries() throws {
        var phrases = DesktopPhrases()
        let quiet = [Float](repeating: 0, count: 800)
        let sound = [Float](repeating: 0.12, count: 800)
        for _ in 0 ..< 20 { #expect(phrases.append(quiet) == nil) }
        #expect(phrases.append(sound) == nil)
        #expect(phrases.finish() == nil)
        for _ in 0 ..< 8 { #expect(phrases.append(quiet) == nil) }
        for _ in 0 ..< 13 { #expect(phrases.append(sound) == nil) }
        let firstChunk = phrases.append(sound)
        let partial = try #require(firstChunk)
        #expect(!partial.final && partial.samples.prefix(4800).allSatisfy { $0 == 0 })
        for _ in 0 ..< 10 { #expect(phrases.append(quiet) == nil) }
        let lastChunk = phrases.append(quiet)
        let last = try #require(lastChunk)
        #expect(last.final && last.samples.count == 24800)
        #expect(phrases.finish() == nil)
        for _ in 0 ..< 3 { _ = phrases.append(sound) }
        #expect(phrases.finish()?.final == true)
    }

    @Test("The microphone list marks an iPhone that macOS connects")
    func phoneMicrophone() {
        #expect(DictationMicrophone.isPhone(kAudioDeviceTransportTypeContinuityCaptureWireless))
        #expect(DictationMicrophone.isPhone(kAudioDeviceTransportTypeContinuityCaptureWired))
        #expect(!DictationMicrophone.isPhone(kAudioDeviceTransportTypeBuiltIn) && !DictationMicrophone.isPhone(nil))
        let phone = DictationMicrophone(id: "a", name: "Pocket", device: 0, isPhone: true)
        #expect(phone.title == "Pocket · iPhone microphone")
    }

    @Test("Offline speech reads the words early in a pause, one time")
    func earlyWords() {
        var phrases = DesktopPhrases()
        let quiet = [Float](repeating: 0, count: 800)
        let sound = [Float](repeating: 0.12, count: 800)
        for _ in 0 ..< 6 { #expect(phrases.append(sound) == nil) }
        let pause = (0 ..< 11).map { _ in phrases.append(quiet) }
        #expect(pause.compactMap(\.self).map(\.final) == [false, true])
        #expect(pause[3]?.samples.count == 8000)
    }

    @Test("Offline speech drops an in-flight result when the screen is protected")
    func offlineSpeechPrivacy() async {
        let result = Mutex<[DictationStreamEvent]>([])
        let allow = Mutex(true)
        let (source, sink) = AsyncThrowingStream.makeStream(of: [Float].self)
        sink.yield([Float](repeating: 0.1, count: 16000))
        sink.finish()
        await DesktopPhrases.listen(
            source,
            allowed: { allow.withLock { $0 } },
            recognize: { _ in
                allow.withLock { $0 = false }
                return "Open Calendar"
            },
            send: { event in result.withLock { $0.append(event) } }
        )
        #expect(result.withLock { $0 } == [.interrupted(.permissionLost)])
    }

    @Test("Offline speech emits one final transcript after a partial result")
    func offlineSpeechDraft() async {
        let result = Mutex<[DictationStreamEvent]>([])
        let (source, sink) = AsyncThrowingStream.makeStream(of: [Float].self)
        sink.yield([Float](repeating: 0.1, count: 16000))
        sink.yield([Float](repeating: 0, count: 8800))
        sink.finish()
        await DesktopPhrases.listen(
            source,
            allowed: { true },
            recognize: { _ in "Open Calendar" },
            send: { event in result.withLock { $0.append(event) } }
        )
        #expect(result.withLock { $0 } == [.volatile("Open Calendar"), .finalized("Open Calendar")])
    }
}

extension DesktopAskTests {
    private final class ToolReplies: Sendable {
        let buffer = Mutex(Data())

        var lines: [String] {
            buffer.withLock { bytes in
                guard let data = String(data: bytes, encoding: .utf8) else { return [] }
                return Array(data.components(separatedBy: "\n").dropLast())
            }
        }

        func result(_ line: String) throws -> (failed: Bool, text: String) {
            let packet = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let body = try #require(packet["result"] as? [String: Any])
            let failed = try #require(body["isError"] as? Bool)
            let parts = try #require(body["content"] as? [[String: Any]])
            return try (failed, #require(parts.first?["text"] as? String))
        }
    }

    @Test(
        "The bundled helper exchanges a reviewed control only with a signed Mac app",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_DESKTOP_BRIDGE"] != nil)
    )
    func signedDesktopBridge() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let host = "vetro-test-" + UUID().uuidString.prefix(12)
        let socket = DesktopTool.socket(host: host)
        let directory = URL(filePath: socket).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: directory)
        }
        let app = try #require(front.front)
        link.connect(on: mac, to: app, readOnly: true, options: .init(client: .codex), path: socket)
        try #require(link.connected)
        let helper = try fixtureHelper(in: directory, identifier: host)
        try await useHelper(helper, on: mac)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
    }

    private func fixtureHelper(in directory: URL, identifier: String) throws -> URL {
        let bundle = directory.appending(path: "Test.app", directoryHint: .isDirectory)
        let helper = URL(filePath: bundle.path + AgentHookSettings.helperPath)
        let original = URL(filePath: Bundle.main.bundlePath + AgentHookSettings.helperPath)
        try FileManager.default.createDirectory(
            at: helper.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let info = ["CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: bundle.appending(path: "Contents/Info.plist"))
        try FileManager.default.copyItem(at: original, to: helper)
        return helper
    }

    @Test(
        "A local SDK client can use a reviewed control once through the signed helper",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_MCP_SDK"] != nil)
    )
    func connectedClient() async throws {
        let environment = ProcessInfo.processInfo.environment
        let node = try #require(environment["VETRO_TEST_NODE"])
        let sdk = try #require(environment["VETRO_TEST_MCP_SDK"])
        let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "scripts/check-desktop-tools.mjs")
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let link = mac.ask.services.link
        let host = "vetro-sdk-" + UUID().uuidString.prefix(12)
        let socket = DesktopTool.socket(host: host)
        let directory = URL(filePath: socket).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        let child = Process()
        defer {
            if child.isRunning { child.terminate() }
            link.disconnect()
            try? FileManager.default.removeItem(at: directory)
        }
        let app = try #require(front.front)
        link.connect(on: mac, to: app, readOnly: false, path: socket)
        try #require(link.connected)
        let helper = try fixtureHelper(in: directory, identifier: host)
        child.executableURL = URL(filePath: node)
        child.arguments = [script.path, sdk, helper.path]
        child.environment = [:]
        try child.run()
        for name in ["Search", "Preview"] {
            try await waitUntil { if case .share = desktop.phase { true } else { !child.isRunning } }
            guard case let .share(items) = desktop.phase, items.map(\.name) == [name] else {
                Issue.record("Missing SDK request for \(name)")
                return
            }
            await link.share(on: mac)
            try await waitUntil { if case .review = desktop.phase { true } else { !child.isRunning } }
            guard case let .review(item, action, _) = desktop.phase, item.name == name else {
                Issue.record("Missing SDK review for \(name)")
                return
            }
            try #require(windows.pressed.isEmpty && action == (name == "Search" ? .type("Train times") : .press))
            if name == "Search" { try #require(windows.state.withLock { $0.typed.isEmpty }) }
            await desktop.approve(on: mac)
        }
        try await waitUntil { !child.isRunning }
        #expect(child.terminationStatus == 0)
        #expect(windows.pressed == ["Preview"] && windows.state.withLock { $0.typed } == ["Search: Train times"])
    }

    private func useHelper(_ helper: URL, on mac: HostSessionController) async throws {
        let desktop = mac.ask.services.desktop
        let link = mac.ask.services.link
        let child = Process()
        child.executableURL = helper
        child.arguments = ["--mcp"]
        child.environment = [:]
        let incoming = Pipe()
        let outgoing = Pipe()
        child.standardInput = incoming
        child.standardOutput = outgoing
        let replies = ToolReplies()
        outgoing.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            replies.buffer.withLock { $0.append(data) }
        }
        defer {
            outgoing.fileHandleForReading.readabilityHandler = nil
            if child.isRunning { child.terminate() }
        }
        try child.run()
        let start = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"codex"}}}
        {"jsonrpc":"2.0","method":"notifications/initialized"}
        {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"look","arguments":{"find":"Preview"}}}

        """
        try incoming.fileHandleForWriting.write(contentsOf: Data(start.utf8))
        try await waitUntil { if case .share = desktop.phase { true } else { replies.lines.count >= 2 } }
        let signed = ProcessInfo.processInfo.environment["VETRO_TEST_DESKTOP_BRIDGE"] == "signed"
        if signed {
            try #require(link.isPending && link.reportedClient == .codex && replies.lines.count == 1)
            await link.share(on: mac)
            try await waitUntil { replies.lines.count == 2 }
        }
        let result = try replies.result(#require(replies.lines.last))
        #expect(result.failed == !signed)
        #expect(result.text.contains("Preview") == signed)
        #expect(!result.text.contains("Send"))
        try incoming.fileHandleForWriting.close()
        try await waitUntil { !child.isRunning }
        #expect(child.terminationStatus == 0)
    }
}

extension DesktopAskTests {
    @Test("Changing a paused request keeps the original until a valid replacement starts")
    func changeRequest() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        desktop.beginReplacement(on: mac)
        desktop.replacement = "  "
        await desktop.startReplacement(on: mac)
        #expect(desktop.isPaused && desktop.words == "Preview" && desktop.remaining.count == 1)
        desktop.replacement = "Read this window"
        await desktop.startReplacement(on: mac)
        #expect(desktop.phase == .readConsent && desktop.words == "Read this window")
        #expect(desktop.replacement == nil && desktop.remaining.isEmpty && desktop.total == 1)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        #expect(windows.pressed.isEmpty)
    }

    @Test("A replacement needs the original app and a live review and cannot interrupt a field")
    func changeRequestContext() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = "Type “Test” into Search"
        await desktop.find(on: mac)
        desktop.beginReplacement(on: mac)
        #expect(desktop.replacement == nil && !desktop.isPaused)
        desktop.reset()
        desktop.words = "Preview"
        await desktop.find(on: mac)
        desktop.beginReplacement(on: mac)
        desktop.replacement = "Open Calendar"
        front.front = nil
        await desktop.startReplacement(on: mac)
        #expect(desktop.phase == .ended(.changed) && desktop.replacement == nil && desktop.words.isEmpty)
        #expect(windows.pressed.isEmpty)
    }
}
