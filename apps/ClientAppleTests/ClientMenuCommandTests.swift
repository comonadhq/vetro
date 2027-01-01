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
        #expect(phone.store.menus.sent == save)
        first.cancel()
        await phone.stop()
    }

    @Test(
        "A run with no answer is not sent again, and the phone says to look at the Mac"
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
        try await phone.receive(.inputBlock(.viewOnly))
        try await phone.wait { phone.store.inputBlockReason == .viewOnly }

        phone.store.openMenuSearch()
        phone.store.setMenuSearchWord("save")
        #expect(phone.store.menus.searchID == nil)
        phone.store.dismissInputBlockNotice()
        try await phone.store.runMenuCommand(phone.command("Save"))
        #expect(await phone.runs().isEmpty)
        #expect(phone.store.visibleInputBlock == .viewOnly)
        await phone.stop()
    }

    @Test("After a password field, the phone asks the Mac again [control:client-menu-password]")
    func passwordFieldDoesNotStayABlock() async throws {
        let phone = try await MenuPhone.start()
        try await phone.receive(.inputBlock(.passwordField))
        try await phone.wait { phone.store.inputBlockReason == .passwordField }

        phone.store.setMenuSearchWord("save")
        #expect(try await phone.nextSearch().word == "save")

        phone.store.dismissInputBlockNotice()
        let run = Task { try await phone.store.runMenuCommand(phone.command("Save")) }
        try await phone.wait { await !phone.runs().isEmpty }
        let id = try #require(await phone.runs().first).id
        try await phone.receive(.menuRunResult(requestID: id, .inputBlocked(.passwordField)))
        try await phone.wait { phone.store.visibleInputBlock == .passwordField }
        #expect(phone.store.menus.notice == nil)
        run.cancel()
        await phone.stop()
    }

    @Test("A run that waits goes away when the Mac was blocked in that time [control:client-menu-queue]")
    func waitingRunGoesAway() async throws {
        let phone = try await MenuPhone.start()
        await phone.transport.holdNextSend()
        let earlier = Task { await phone.store.sendControlMessage(.ping(timestampMs: 1)) }
        try await phone.wait { await phone.transport.isHoldingSend }
        let run = Task { try await phone.store.runMenuCommand(phone.command("Save")) }
        try await phone.wait { phone.store.menus.runID != nil }

        try await phone.receive(.inputBlock(.passwordField))
        try await phone.wait { phone.store.inputBlockReason == .passwordField }
        try await phone.receive(.inputBlock(nil))
        try await phone.wait { phone.store.inputBlockReason == nil }
        await phone.transport.releaseHeldSend()
        await earlier.value
        try await run.value

        #expect(await phone.runs().isEmpty)
        #expect(phone.store.menus.runID == nil)
        #expect(phone.store.menus.notice?.key == "The Mac picture changed. Try again.")
        await phone.stop()
    }

    @Test("A tap before the picture is ready says so [control:client-menu-not-ready]")
    func tapBeforeThePictureIsReady() async throws {
        let phone = try await MenuPhone.start()
        phone.store.displayFocusState.pendingRequestID = UUID()

        try await phone.store.runMenuCommand(phone.command("Save"))

        #expect(await phone.runs().isEmpty)
        #expect(phone.store.menus.notice?.key == "The Mac picture changed. Try again.")
        await phone.stop()
    }

    @Test("A command does not run and does not drop a locked item [control:client-menu-drag-lock]")
    func commandWaitsForTheDrop() async throws {
        let phone = try await MenuPhone.start()
        let save = try ShortcutBarKey.command(phone.command("Save"))
        phone.store.lockItem()

        await phone.store.press(save, in: .otherApps)
        await phone.store.sendQueueTail?.value

        #expect(phone.store.menus.notice?.key == "Tap to drop the item first, then try again.")
        #expect(await phone.runs().isEmpty)
        #expect(phone.store.dragLock == .locked)
        #expect(phone.store.dispatchedHeldButtons == [.left])

        phone.store.dropLockedItem()
        let run = Task { await phone.store.press(save, in: .otherApps) }
        try await phone.wait { await phone.runs().count == 1 }
        #expect(phone.store.menus.notice == nil)
        run.cancel()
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
        let scope = try ShortcutScope.app(MenuPhone.appID())
        #expect(ShortcutBarKeys.load(hostKey: hostKey, from: defaults).keys(in: scope).first == .command(save))
        #expect(ShortcutBarKeys.load(hostKey: "another Mac", from: defaults) == ShortcutBarKeys())

        try await phone.receive(.frontmostApp(FrontmostAppBundleID("com.example.other")))
        try await phone.wait { phone.store.keptCommandsOfFrontApp.isEmpty }

        let host = try #require(phone.store.pairedHosts.first)
        await phone.stop()
        await phone.store.removeHost(host)
        #expect(ShortcutBarKeys.load(hostKey: hostKey, from: defaults) == ShortcutBarKeys())
    }

    @Test("A person removes a kept key also while the Mac blocks input [control:client-menu-kept-blocked]")
    func keptKeyCanGoWhileTheMacBlocksInput() async throws {
        let phone = try await MenuPhone.start()
        try await phone.receive(.frontmostApp(MenuPhone.appID()))
        try await phone.wait { phone.store.frontmostAppBundleID != nil }
        try phone.store.setKept(true, phone.command("Save"))
        phone.store.handleIncomingInputBlock(.screenLocked)

        let sheet = CommandsSheetView(
            store: phone.store,
            facts: phone.store.functionFacts,
            actions: [],
            openHome: { _ in },
            closeThen: { _ in }
        )
        let text = try await recognizeRenderedLines(in: sheet, style: .light).map(\.text).joined(separator: " ")

        #expect(text.contains("The Mac is locked"), "\(text)")
        #expect(text.contains("Save"), "\(text)")
        await phone.stop()
    }

    @Test("A kept command that is off shows as off before the first letter [control:client-menu-kept-off]")
    func keptCommandThatIsOff() async throws {
        let phone = try await MenuPhone.start(keeping: ["Save", "Close"])
        let (save, close) = try (phone.command("Save"), phone.command("Close"))

        phone.store.openMenuSearch()
        let first = try await phone.nextSearch()
        #expect(first.word == "File ▸ Save")
        #expect(await phone.searches().count == 1)
        try await phone.receive(.menuSearchAnswer(requestID: first.id, phone.found("Save", isAvailable: false)))
        let second = try await phone.nextSearch(after: 1)
        #expect(second.word == "File ▸ Close")
        try await phone.receive(.menuSearchAnswer(requestID: second.id, phone.found("Close")))
        try await phone.wait { phone.store.menus.keptCheck == nil }

        #expect([save, close].map { phone.store.keptRow($0).isAvailable } == [false, true])
        #expect(phone.store.menus.keptRows.count == 2)
        #expect(phone.store.menus.rows.isEmpty)
        #expect(await phone.searches().count == 2)
        phone.store.closeMenuSearch()
        #expect(phone.store.menus.keptRows.isEmpty)
        await phone.stop()
    }

    @Test("A menu that does not respond does not stop the next question [control:client-menu-kept-silent]")
    func silentMenuDoesNotStopTheChain() async throws {
        let phone = try await MenuPhone.start(keeping: ["Save", "Close"])
        phone.store.openMenuSearch()
        let first = try await phone.nextSearch()
        try await phone.receive(.menuSearchAnswer(
            requestID: first.id,
            .notResponding(MenuApp(bundleID: MenuPhone.appID(), name: "Editor"))
        ))
        let second = try await phone.nextSearch(after: 1)
        try await phone.receive(.menuSearchAnswer(requestID: second.id, phone.found("Close", isAvailable: false)))
        try await phone.wait { phone.store.menus.keptCheck == nil }

        #expect([first.word, second.word] == ["File ▸ Save", "File ▸ Close"])
        #expect(try ["Save", "Close"].map { try phone.store.keptRow(phone.command($0)).isAvailable }
            == [true, false])
        await phone.stop()
    }

    @Test("Typing ends the questions, and an empty word starts them again [control:client-menu-kept-typing]")
    func typingEndsTheQuestions() async throws {
        let phone = try await MenuPhone.start(keeping: ["Save", "Close"])
        phone.store.openMenuSearch()
        let first = try await phone.nextSearch()
        phone.store.setMenuSearchWord("close")
        _ = try await phone.nextSearch(after: 1)
        try await phone.receive(.menuSearchAnswer(requestID: first.id, phone.found("Save", isAvailable: false)))
        try await phone.receive(.ping(timestampMs: 5))
        try await phone.wait { await phone.transport.sentControlMessages.contains(.pong(timestampMs: 5)) }
        let wordsWhileTyping = await phone.searches().map(\.word)
        let rowsWhileTyping = phone.store.menus.keptRows

        phone.store.setMenuSearchWord("")

        #expect(wordsWhileTyping == ["File ▸ Save", "close"])
        #expect(rowsWhileTyping.isEmpty)
        #expect(try await phone.nextSearch(after: 2).word == "File ▸ Save")
        await phone.stop()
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
}

@MainActor
struct MenuPhone {
    let store: WorkspaceStore
    let transport: RecordingCareControlTransport

    static func start(
        answerLimit: Duration = .seconds(3),
        defaults: UserDefaults? = nil,
        lock: FaceIDLockController? = nil
    ) async throws -> Self {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore(
            productivityConfig: ClientProductivityConfiguration(
                toolbarDefaults: defaults,
                menuAnswerLimit: answerLimit
            ),
            lock: lock
        )
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }
        return Self(store: store, transport: transport)
    }

    static func start(keeping titles: [String], lock: FaceIDLockController? = nil) async throws -> Self {
        let phone = try await start(defaults: UserDefaults(suiteName: "vetro.menu.\(UUID().uuidString)"), lock: lock)
        try await phone.receive(.frontmostApp(appID()))
        try await phone.wait { phone.store.frontmostAppBundleID != nil }
        for title in titles.reversed() {
            try phone.store.setKept(true, phone.command(title))
        }
        return phone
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

    func found(_ title: String, isAvailable: Bool = true) throws -> MenuSearchOutcome {
        let row = try MenuCommandMatch(command: command(title), isAvailable: isAvailable, shortcut: nil)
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
