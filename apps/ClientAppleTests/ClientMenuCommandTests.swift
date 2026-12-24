import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Client Menu Commands", .serialized)
@MainActor
struct ClientMenuCommandTests {
    @Test("Fast typing sends one search, and only the newest answer shows [control:client-menu-newest]")
    func newestAnswerShows() async throws {
        let phone = try await MenuPhone.start()
        for word in ["c", "cl", "clo"] {
            phone.store.setMenuSearchWord(word)
        }
        let first = try await phone.nextSearch()
        #expect(first.word == "clo")

        phone.store.setMenuSearchWord("close")
        let second = try await phone.nextSearch(after: 1)
        try await phone.receive(.menuSearchAnswer(requestID: first.id, phone.found("Clone")))
        try await phone.receive(.menuSearchAnswer(requestID: second.id, phone.found("Close")))
        try await phone.wait { !phone.store.menus.rows.isEmpty }

        #expect(phone.store.menus.rows.map(\.command.title) == ["Close"])
        #expect(await phone.searches().count == 2)
        await phone.stop()
    }

    @Test("A search with no answer says so and can start again [control:client-menu-no-answer]")
    func searchWithNoAnswer() async throws {
        let phone = try await MenuPhone.start(answerLimit: .milliseconds(80))
        phone.store.setMenuSearchWord("save")
        try await phone.wait { phone.store.menus.hasNoAnswer }

        phone.store.searchMenus()
        let again = try await phone.nextSearch(after: 1)
        #expect(!phone.store.menus.hasNoAnswer)
        #expect(again.word == "save")
        await phone.stop()
    }

    @Test("Two fast taps run one command, and the sheet closes [control:client-menu-run-once]")
    func twoTapsRunOneCommand() async throws {
        let phone = try await MenuPhone.start()
        let save = try phone.command("Save")
        phone.store.openMenuSearch()

        let first = Task { await phone.store.runMenuCommand(save) }
        let second = Task { await phone.store.runMenuCommand(save) }
        try await phone.wait { await !phone.runs().isEmpty }
        await second.value

        #expect(!phone.store.menus.isSheetPresented)
        let runs = await phone.runs()
        #expect(runs.map(\.command) == [save])
        try await phone.receive(.menuRunResult(requestID: #require(runs.first).id, .pressed))
        try await phone.wait { phone.store.menus.pressCount == 1 }
        #expect(phone.store.menus.notice == nil)
        first.cancel()
        await phone.stop()
    }

    @Test(
        "A run with no answer is not sent again, and the phone says to look at the Mac [control:client-menu-run-once]"
    )
    func runWithNoAnswer() async throws {
        let phone = try await MenuPhone.start(answerLimit: .milliseconds(80))

        try await phone.store.runMenuCommand(phone.command("Save"))

        #expect(phone.store.menus.notice?.key
            == "The Mac app gave no answer. Look at the Mac before you try again.")
        #expect(phone.store.menus.runID == nil)
        #expect(await phone.runs().count == 1)
        await phone.stop()
    }

    @Test("A blocked Mac gets no search and no run [control:client-menu-blocked]")
    func blockedMacGetsNothing() async throws {
        let phone = try await MenuPhone.start()
        try await phone.receive(.inputBlock(.passwordField))
        try await phone.wait { phone.store.inputBlockReason == .passwordField }

        phone.store.openMenuSearch()
        phone.store.setMenuSearchWord("save")
        try await phone.store.runMenuCommand(phone.command("Save"))
        #expect(phone.store.menus.searchID == nil)
        #expect(await phone.runs().isEmpty)

        phone.store.openMenuSearch()
        phone.store.setMenuSearchWord("close")
        try await phone.receive(.inputBlock(nil))
        #expect(try await phone.nextSearch().word == "close")
        await phone.stop()
    }

    @Test("A kept command returns after a restart, for its Mac and its app only [control:client-menu-kept]")
    func keptCommandReturns() async throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.menu.\(UUID().uuidString)"))
        let phone = try await MenuPhone.start(defaults: defaults)
        try await phone.receive(.frontmostApp(MenuPhone.appID()))
        try await phone.wait { phone.store.frontmostAppBundleID != nil }
        let save = try phone.command("Save")
        phone.store.setKept(true, save)
        #expect(phone.store.keptCommandsOfFrontApp == [save])

        let hostKey = try #require(phone.store.activeConnectedHostPublicKeyHex)
        let restarted = ClientProductivityState(from: ClientProductivityConfiguration(toolbarDefaults: defaults))
        #expect(restarted.isShortcutBarVisible)
        #expect(KeptMenuCommands.load(hostKey: hostKey, from: defaults) == [save])
        #expect(KeptMenuCommands.load(hostKey: "another Mac", from: defaults).isEmpty)

        try await phone.receive(.frontmostApp(FrontmostAppBundleID("com.example.other")))
        try await phone.wait { phone.store.keptCommandsOfFrontApp.isEmpty }

        let host = try #require(phone.store.pairedHosts.first)
        await phone.stop()
        await phone.store.removeHost(host)
        #expect(KeptMenuCommands.load(hostKey: hostKey, from: defaults).isEmpty)
    }

    @Test("One damaged entry does not delete the other kept commands [control:client-menu-kept]")
    func damagedEntryIsDropped() throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.menu.\(UUID().uuidString)"))
        let save = try MenuCommandName(app: MenuPhone.appID(), path: ["File", "Save"])
        KeptMenuCommands.save([save], hostKey: "mac", to: defaults)
        let key = try #require(defaults.dictionaryRepresentation().keys.first { $0.hasSuffix(".mac") })
        let saved = try #require(defaults.array(forKey: key))
        defaults.set([["com.example.editor"], 7] + saved, forKey: key)

        #expect(KeptMenuCommands.load(hostKey: "mac", from: defaults) == [save])
    }

    @Test("The end of a Session clears the word, the rows and the waiting run [control:client-menu-clears]")
    func endOfTheSessionClears() async throws {
        let phone = try await MenuPhone.start()
        phone.store.openMenuSearch()
        phone.store.setMenuSearchWord("save")
        let search = try await phone.nextSearch()
        try await phone.receive(.menuSearchAnswer(requestID: search.id, phone.found("Save")))
        try await phone.wait { !phone.store.menus.rows.isEmpty }

        await phone.stop()

        #expect(phone.store.menus == ClientMenuState())
    }

    @Test("A shortcut shows the signs of macOS and reads as words [control:client-menu-shortcut]")
    func shortcutReadsAsWords() throws {
        let saveAs = try MenuShortcut(modifiers: [.command, .shift, .option], key: "S")
        #expect(saveAs.legend == "⌥⇧⌘S")
        #expect(saveAs.spokenName == "Option Shift Command S")
        #expect(try MenuShortcut(modifiers: [.control], key: "↑").spokenName == "Control Up Arrow")
    }

    @Test("The last of the tools stays on the screen [control:tool-fan-angle]")
    func lastToolStaysOnTheScreen() {
        let count = ScreenTool.allCases.count
        #expect(count == 7)
        #expect(ToolFanGeometry.angle(at: 0, of: count).degrees == 0)
        #expect(ToolFanGeometry.angle(at: count - 1, of: count).degrees == 85)
    }
}

@MainActor
private struct MenuPhone {
    let store: WorkspaceStore
    let transport: RecordingCareControlTransport

    static func start(
        answerLimit: Duration = .seconds(3),
        defaults: UserDefaults? = nil
    ) async throws -> Self {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore(
            productivityConfig: ClientProductivityConfiguration(
                toolbarDefaults: defaults,
                menuAnswerLimit: answerLimit
            )
        )
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }
        return Self(store: store, transport: transport)
    }

    static func appID() throws -> FrontmostAppBundleID {
        try FrontmostAppBundleID("com.example.editor")
    }

    func stop() async {
        await store.disconnect(reason: "test complete")
    }

    func command(_ title: String) throws -> MenuCommandName {
        try MenuCommandName(app: Self.appID(), path: ["File", title])
    }

    func found(_ title: String) throws -> MenuSearchOutcome {
        let row = try MenuCommandMatch(command: command(title), isAvailable: true, shortcut: nil)
        let app = try MenuApp(bundleID: Self.appID(), name: "Editor")
        return try .found(MenuMatches(app: app, rows: [row], hasMore: false))
    }

    func receive(_ message: ControlMessage) async throws {
        try await ClientCareTestSupport.enqueueControl(message, on: transport)
    }

    func wait(_ condition: @escaping @MainActor () async -> Bool) async throws {
        try await ClientCareTestSupport.waitUntilCareCondition(condition)
    }

    func searches() async -> [(id: UUID, word: String)] {
        await transport.sentControlMessages.compactMap {
            if case let .searchMenuCommands(id, text) = $0 { (id, text.value) } else { nil }
        }
    }

    func nextSearch(after count: Int = 0) async throws -> (id: UUID, word: String) {
        try await wait { await searches().count > count }
        return try await #require(searches().last)
    }

    func runs() async -> [(id: UUID, command: MenuCommandName)] {
        await transport.sentControlMessages.compactMap {
            if case let .runMenuCommand(id, _, command) = $0 { (id, command) } else { nil }
        }
    }
}
