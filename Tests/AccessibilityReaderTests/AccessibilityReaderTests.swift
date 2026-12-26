import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("Accessibility Reader Tests")
struct AccessibilityReaderTests {
    @Test("A search gives the commands with their menu, state and shortcut [control:menu-search-matches]")
    func searchGivesTheCommands() async throws {
        let menus = FakeMenus([
            FakeItem("File", items: [
                FakeItem("Close", key: "W"),
                FakeItem("Save", isEnabled: false, key: "S"),
                FakeItem("Export", items: [FakeItem("Save for Web")])
            ]),
            FakeItem("Saved", isEnabled: false, items: [FakeItem("One")])
        ])

        let rows = try await rows(menus, "save")

        #expect(rows == [
            Row(["File", "Save"], isAvailable: false, key: "S"),
            Row(["File", "Export", "Save for Web"], isAvailable: true, key: nil),
            Row(["Saved", "One"], isAvailable: false, key: nil)
        ])
    }

    @Test("A full path gives only that command, with its state [control:menu-exact-path]")
    func fullPathGivesOnlyThatCommand() async throws {
        let menus = FakeMenus([
            FakeItem("File", items: [
                FakeItem("Save", isEnabled: false, key: "S"),
                FakeItem("Save As…"),
                FakeItem("Save All")
            ])
        ])

        #expect(try await rows(menus, "File ▸ Save") == [Row(["File", "Save"], isAvailable: false, key: "S")])
        #expect(try await rows(menus, "File ▸ Sav").isEmpty)
    }

    @Test(
        "A personal name stays on the Mac, also when it matches the word [control:menu-personal-names]",
        arguments: [
            PersonalMenu(items: [FakeItem("Secret plan", action: "_openRecentDocument:"), FakeItem("Secret Mode")]),
            PersonalMenu(
                items: [FakeItem("Secret plan"), FakeItem("Clear Menu", action: "clearRecentDocuments:")],
                left: []
            ),
            PersonalMenu(items: [FakeItem("Secret plan", action: "makeKeyAndOrderFront:"), FakeItem("Secret Mode")]),
            PersonalMenu(items: [FakeItem("Secret plan", action: "cmdRecentFoldersItem:"), FakeItem("Secret Mode")]),
            PersonalMenu(
                items: [
                    FakeItem("Secret plan", action: "goTo:"),
                    FakeItem("Secret bank", action: "goTo:"),
                    FakeItem("Secret Mode", action: "toggleMode:")
                ],
                isBrowser: true
            ),
            PersonalMenu(
                items: [
                    FakeItem("Secret plan", action: "menuItemHit:"),
                    FakeItem("Secret bank", action: "menuItemHit:", key: "1"),
                    FakeItem("Secret Mode", action: "menuItemHit:", key: "M")
                ],
                isBrowser: true
            ),
            PersonalMenu(
                items: [
                    FakeItem("Secret plan", action: "openHistoryMenuItem:"),
                    FakeItem("Secret Mode", action: "commandDispatch:"),
                    FakeItem("Other", action: "commandDispatch:")
                ],
                isBrowser: true
            ),
            PersonalMenu(
                items: [FakeItem("Secret plan", action: "activateTab:"), FakeItem("Secret Mode", action: "mode:")],
                isBrowser: true
            )
        ]
    )
    func personalNamesStay(menu: PersonalMenu) async throws {
        let menus = FakeMenus([FakeItem("Menu", items: menu.items)])

        #expect(try await rows(menus, "secret", isBrowser: menu.isBrowser).map(\.path.last) == menu.left)
        let preparation = try await reader(menus).prepare(
            command(["Menu", "Secret plan"]),
            in: front(isBrowser: menu.isBrowser)
        )
        #expect(refusal(preparation) == .commandNotFound)
    }

    @Test("One bookmark in a folder stays on the Mac")
    func bookmarkInAFolderStays() async throws {
        let folder = FakeItem("Folder", items: [FakeItem("Secret plan", action: "goTo:")])
        let menus = FakeMenus([FakeItem("Bookmarks", items: [folder, FakeItem("Edit Secret", action: "edit:")])])

        #expect(try await rows(menus, "secret", isBrowser: true).map(\.path.last) == ["Edit Secret"])
    }

    @Test("A menu with an item that cannot be read gives no names")
    func menuThatIsNotCompleteGivesNoNames() async throws {
        let menus = FakeMenus([FakeItem("Recent", items: [
            FakeItem("Secret plan"),
            FakeItem("Clear Menu", action: "clearRecentDocuments:")
        ])])
        menus.remove("Clear Menu")

        #expect(try await rows(menus, "secret").isEmpty)
    }

    @Test("The Apple menu is never a part of the search")
    func appleMenuIsNotRead() async throws {
        #expect(try await rows(FakeMenus([]), "lock").isEmpty)
    }

    @Test("A press runs the command that the person read [control:menu-press-exact]")
    func pressRunsTheCommand() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Export", items: [FakeItem("PDF…")])])])

        #expect(try await press(menus, ["File", "Export", "PDF…"]) == .pressed)
        #expect(menus.pressed == ["PDF…"])
    }

    @Test("A command that changed does not run")
    func changedCommandDoesNotRun() async throws {
        let file = FakeItem("File", items: [
            FakeItem("Undo Typing", action: "undo:"),
            FakeItem("Copy", action: "itemSelected:"),
            FakeItem("Copy", action: "itemSelected:"),
            FakeItem("Paste", action: "itemSelected:"),
            FakeItem("Off", isEnabled: false)
        ])
        #expect(try await press(FakeMenus([file]), ["File", "Undo Move"]) == .commandNotFound)
        #expect(try await press(FakeMenus([file]), ["File", "Copy"]) == .commandOff)
        #expect(try await press(FakeMenus([file]), ["File", "Off"]) == .commandOff)

        let renamed = FakeMenus([file])
        let late = try await press(renamed, ["File", "Undo Typing"]) {
            renamed.change("Undo Typing") { $0.title = "Undo Move" }
        }
        #expect(late == .commandNotFound)
        let disabled = FakeMenus([file])
        let off = try await press(disabled, ["File", "Undo Typing"]) {
            disabled.change("Undo Typing") { $0.isEnabled = false }
        }
        #expect(off == .commandOff)
        #expect(renamed.pressed.isEmpty)
        #expect(disabled.pressed.isEmpty)
    }

    @Test("Two items with one title and one action are one command")
    func twinItemsAreOneCommand() async throws {
        let menus = FakeMenus([FakeItem("View", items: [
            FakeItem("Zoom In", action: "zoomIn:", key: "+"),
            FakeItem("Zoom In", action: "zoomIn:", key: "=")
        ])])

        #expect(try await rows(menus, "zoom") == [Row(["View", "Zoom In"], isAvailable: true, key: "+")])
        #expect(try await press(menus, ["View", "Zoom In"]) == .pressed)
    }

    @Test("A press stops when another app comes to the front [control:menu-press-front]")
    func pressNeedsTheFrontApp() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Save")])])
        let late = try await press(menus, ["File", "Save"]) {
            menus.state.withLock { $0.isFrontmost = false }
        }
        #expect(late == .appNotInFront)

        let other = try MenuCommandName(app: FrontmostAppBundleID("x.y"), path: ["File", "Save"])
        #expect(try await refusal(reader(menus).prepare(other, in: front())) == .appNotInFront)
        #expect(menus.pressed.isEmpty)
    }

    @Test("A press with no answer is sent one time and says so [control:menu-press-once]")
    func pressWithNoAnswer() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Print…")])])
        menus.state.withLock { $0.pressFailure = .noAnswer }

        #expect(try await press(menus, ["File", "Print…"]) == .unconfirmed)
        #expect(menus.pressed == ["Print…"])
    }

    @Test(
        "An app that does not answer or needs access is named [control:menu-search-refusals]",
        arguments: [AccessibilityFailure.notAllowed, .noAnswer, .gone]
    )
    func failuresAreNamed(failure: AccessibilityFailure) async throws {
        let menus = FakeMenus([])
        menus.state.withLock { $0.barFailure = failure }
        let front = try front()
        let expected: MenuSearchOutcome = switch failure {
        case .notAllowed: .accessNeeded(front.app)
        case .noAnswer: .notResponding(front.app)
        case .gone: .noMenus
        }

        #expect(try await reader(menus).searchMenus(for: MenuSearchText("save"), in: front) == expected)
    }

    @Test("A very large menu does not hide the next one [control:menu-search-limits]")
    func largeMenuIsSkipped() async throws {
        let large = (0 ... AccessibilityReader.maxLevelCount).map { FakeItem("Zoom \($0)") }
        let menus = FakeMenus([
            FakeItem("Places", items: large),
            FakeItem("Levels", items: Array(large.dropLast())),
            FakeItem("Window", items: [FakeItem("Zoom")])
        ])

        let outcome = try await reader(menus).searchMenus(for: MenuSearchText("zoom"), in: front())
        guard case let .found(matches) = outcome else {
            Issue.record("Expected matches")
            return
        }
        #expect(matches.rows.count == 20)
        #expect(matches.hasMore)
        #expect(try await rows(menus, "window zoom") == [Row(["Window", "Zoom"], isAvailable: true, key: nil)])
    }

    @Test("A slow app gives the part that the search read in 700 ms")
    func slowAppGivesAPart() async throws {
        let menus = FakeMenus((0 ..< 40).map { FakeItem("Menu \($0)", items: [FakeItem("Zoom \($0)")]) })
        menus.state.withLock { $0.readDuration = .milliseconds(10) }
        let start = menus.now

        let outcome = try await reader(menus).searchMenus(for: MenuSearchText("zoom"), in: front())
        guard case let .found(matches) = outcome else {
            Issue.record("Expected matches")
            return
        }
        #expect(matches.hasMore)
        #expect(matches.rows.count == 14)
        #expect(start.duration(to: menus.now) == .milliseconds(700))
    }

    @Test("One item with no answer drops only its own menu")
    func itemWithNoAnswerDropsItsMenu() async throws {
        let menus = FakeMenus([
            FakeItem("File", items: [FakeItem("Save")]),
            FakeItem("Slow", items: [FakeItem("Save All"), FakeItem("Hangs")]),
            FakeItem("Window", items: [FakeItem("Save Window")])
        ])
        menus.state.withLock { $0.silentTitles = ["Hangs"] }

        #expect(try await rows(menus, "save").map(\.path.last) == ["Save", "Save Window"])
        let nothing = try await reader(menus).searchMenus(for: MenuSearchText("close"), in: front())
        #expect(try nothing == .notResponding(front().app))
    }

    @Test("A slow app gets no press after 300 ms")
    func slowAppGetsNoPress() async throws {
        let menus = FakeMenus([FakeItem("File", items: (0 ..< 60).map { FakeItem("Item \($0)") })])
        menus.state.withLock { $0.readDuration = .milliseconds(10) }
        let start = menus.now

        #expect(try await press(menus, ["File", "Item 59"]) == .notResponding)
        #expect(start.duration(to: menus.now) == .milliseconds(300))
        #expect(menus.pressed.isEmpty)
    }

    @Test("A slow app blocks only the queue of the reader")
    func readsUseTheirOwnQueue() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Save")])])
        _ = try await rows(menus, "save")

        #expect(menus.state.withLock { $0.queues } == ["uk.co.comonad.vetro.host.accessibility"])
    }

    @Test("A search that a newer one replaced reads no menu and gives no answer [control:menu-search-replaced]")
    func cancelledSearchGivesNoAnswer() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Save")])])
        let reader = reader(menus)
        let front = try front()
        let text = try MenuSearchText("save")
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await reader.searchMenus(for: text, in: front)
        }

        #expect(await search.value == nil)
        #expect(menus.state.withLock { $0.queues }.isEmpty)
    }
}

struct PersonalMenu: Sendable {
    let items: [FakeItem]
    var isBrowser = false
    var left = ["Secret Mode"]
}

private struct Row: Equatable {
    let path: [String]
    let isAvailable: Bool
    let key: String?

    init(_ path: [String], isAvailable: Bool, key: String?) {
        self.path = path
        self.isAvailable = isAvailable
        self.key = key
    }
}

private extension AccessibilityReaderTests {
    func reader(_ menus: FakeMenus) -> AccessibilityReader {
        AccessibilityReader(port: menus)
    }

    func front(isBrowser: Bool = false) throws -> FrontApp {
        let app = try MenuApp(bundleID: FrontmostAppBundleID("com.example.editor"), name: "Editor")
        return FrontApp(processID: FakeMenus.processID, app: app, opensWebPages: isBrowser)
    }

    func command(_ path: [String]) throws -> MenuCommandName {
        try MenuCommandName(app: FrontmostAppBundleID("com.example.editor"), path: path)
    }

    func rows(_ menus: FakeMenus, _ word: String, isBrowser: Bool = false) async throws -> [Row] {
        let front = try front(isBrowser: isBrowser)
        guard case let .found(matches) = try await reader(menus).searchMenus(for: MenuSearchText(word), in: front)
        else {
            return []
        }
        return matches.rows.map { Row($0.command.path, isAvailable: $0.isAvailable, key: $0.shortcut?.key) }
    }

    func press(
        _ menus: FakeMenus,
        _ path: [String],
        beforeThePress: () -> Void = {}
    ) async throws -> MenuRunOutcome {
        switch try await reader(menus).prepare(command(path), in: front()) {
        case let .refused(outcome):
            return outcome
        case let .ready(press):
            beforeThePress()
            return press.refusal() ?? press.perform()
        }
    }

    func refusal(_ preparation: MenuPreparation) -> MenuRunOutcome? {
        if case let .refused(outcome) = preparation { outcome } else { nil }
    }
}
