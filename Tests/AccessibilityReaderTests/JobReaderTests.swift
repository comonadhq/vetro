import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader

@Suite("Job Reader Tests")
struct JobReaderTests {
    private static let save: [FakePart] = [
        .text("Do you want to save?"), .text("Your changes go away."), .button("Delete"), .button("Save")
    ]

    @Test("The reader follows the front window and reads its progress [control:job-progress]")
    func readerReadsProgress() async throws {
        let app = FakeJobWindows([.window("Film.mov", [FakePart(role: "AXGroup", parts: [.bar(45.9)])])])
        let (reader, window) = try await follow(app)

        #expect(await reader.look(at: window) == .running(title: "Film.mov", .percent(45)))
        app.edit("AXProgressIndicator") { $0.number = nil }
        #expect(await reader.look(at: window) == .running(title: "Film.mov", .working))
        app.changeFirst([.window("Film.mov")])
        #expect(await reader.look(at: window) == .running(title: "Film.mov", .notShown))
    }

    @Test(
        "A progress value that is no number shows as work [control:job-progress-no-number]",
        arguments: [FakePart.bar(.nan), .bar(.infinity, of: .infinity), .bar(-.infinity), .bar(5, of: .nan)]
    )
    func progressThatIsNoNumber(bar: FakePart) async throws {
        let (reader, window) = try await follow(FakeJobWindows([.window("Film.mov", [bar])]))

        #expect(await reader.look(at: window) == .running(title: "Film.mov", .working))
    }

    @Test("A question that has the focus belongs to its window [control:job-focused-question]")
    func focusedQuestionBelongsToItsWindow() async throws {
        let sheet = FakeJobWindows([.window("Film.mov", [.sheet([.text("One"), .sheet(Self.save)])])])
        sheet.focus { $0.role == "AXSheet" && $0.children.count == Self.save.count }
        let modal = FakeJobWindows([.window("Film.mov"), .window("", isModal: true, Self.save)])
        modal.focus(\.isModal)
        for app in [sheet, modal] {
            let (reader, window) = try await follow(app)
            #expect(try #require(await question(reader, window)).title == "Do you want to save?")
            app.changeFirst([.window("Film.mov")])
            #expect(await reader.look(at: window) == .running(title: "Film.mov", .notShown))
        }

        let palette = FakePart(role: "AXWindow", title: "Colors", subrole: "AXFloatingWindow")
        let film = FakePart(role: "AXWindow", title: "Film.mov", subrole: "AXStandardWindow")
        let ownMain = FakeJobWindows([.window("", isModal: true, Self.save), palette, film])
        ownMain.focus(\.isModal)
        ownMain.makeMain(\.isModal)
        let (ownReader, ownWindow) = try await follow(ownMain)
        guard case .asks(title: "Film.mov", _, _) = await ownReader.look(at: ownWindow) else {
            Issue.record("The Mac followed the question and not the window behind it")
            return
        }

        let alone = FakeJobWindows([.window("", isModal: true, Self.save)])
        let (reader, window) = try await follow(alone)
        #expect(try #require(await question(reader, window)).title == "Do you want to save?")
    }

    @Test("An app with many slow windows can start a job behind its question [control:job-slow-windows]")
    func slowWindowsStartAJob() async throws {
        let others = (0 ..< 6).map { FakePart.window("Film \($0)") }
        for isMainModal in [false, true] {
            let app = FakeJobWindows([.window("Film.mov"), .window("", isModal: true, Self.save)] + others)
            app.focus(\.isModal)
            if isMainModal {
                app.makeMain(\.isModal)
            }
            app.state.withLock { $0.readDuration = .milliseconds(80) }
            let (reader, window) = try await follow(app)
            app.state.withLock { $0.readDuration = .zero }
            #expect(try #require(await question(reader, window)).title == "Do you want to save?")
        }
    }

    @Test("A window on another Space keeps its question and its progress [control:job-other-space]")
    func windowOnAnotherSpace() async throws {
        let app = FakeJobWindows([.window("Film.mov"), .window("", isModal: true, Self.save)])
        let (reader, window) = try await follow(app)
        let dialog = try #require(await question(reader, window))

        app.moveToAnotherSpace(true)
        #expect(await reader.look(at: window) == .notVisible(title: "Film.mov", .notShown))
        guard case .refused(.notReady) = await reader.prepare(button: 0, of: dialog, in: window) else {
            Issue.record("A question that the Mac does not see is not ready")
            return
        }
        app.moveToAnotherSpace(false)
        #expect(await question(reader, window) == dialog)

        var tracker = try JobTracker(id: UUID(), app: front("com.example.film").app)
        for inside in [Self.save, [.text("Save as"), .sheet(Self.save)]] {
            app.changeFirst([.window("Film.mov"), .window("", isModal: true, inside)])
            await tracker.take(reader.look(at: window))
            let id = try #require(tracker.dialogID)
            app.moveToAnotherSpace(true)
            #expect(await !tracker.take(reader.look(at: window)))
            #expect(tracker.dialogID == id)
            app.moveToAnotherSpace(false)
            await tracker.take(reader.look(at: window))
            #expect(tracker.dialogID == id)
        }
        app.changeFirst([.window("Film.mov"), .window("", isModal: true, [.bar(30)])])
        #expect(await reader.look(at: window) == .running(
            title: "Film.mov", .percent(30), isInAnotherWindow: true
        ))
    }

    @Test("A check box shows with its state, and an unclear one offers no button [control:job-check-box]")
    func checkBoxShowsItsState() async throws {
        func look(_ box: FakePart) async throws -> DialogLook {
            let parts = [.text("Remove it?"), box, .button("Remove"), .button("Cancel")]
            let (reader, window) = try await follow(FakeJobWindows([.window("Film.mov", [.sheet(parts)])]))
            return try #require(await question(reader, window))
        }

        #expect(try await look(.box("Delete all files", 1)).message == "☑ Delete all files")
        let empty = try await look(.box("Keep a backup", 0))
        #expect(empty.message == "☐ Keep a backup")
        #expect(empty.choices != .openOnly(.needsMore))
        #expect(try await look(.box("Delete all files", 2)).choices == .openOnly(.needsMore))
        #expect(try await look(.box("", 1)).choices == .openOnly(.needsMore))
    }

    @Test("A prompt of macOS offers no button, and Finder does [control:job-system-prompt]")
    func promptOfTheSystemOffersNoButton() async throws {
        let library = "/System/Library/CoreServices/"
        for (bundleID, path, isProtected) in [
            ("com.example.prompt", library + "Prompt.app", true),
            ("com.apple.finder", library + "Finder.app", false),
            ("com.example.film", "/Applications/Film.app", false)
        ] {
            let app = FakeJobWindows([.window("A", [.sheet(Self.save)])])
            let (reader, window) = try await follow(app, bundleID: bundleID, bundle: URL(fileURLWithPath: path))
            let choices = try #require(await question(reader, window)).choices
            #expect((choices == .openOnly(.protectedApp)) == isProtected, "\(bundleID)")
        }
    }

    @Test("A sheet and a modal window of the app are its question, with their real buttons [control:job-dialog]")
    func dialogGivesItsButtons() async throws {
        let app = FakeJobWindows([.window("Film.mov", [.bar(20), .sheet(Self.save)])])
        let (reader, window) = try await follow(app)
        let buttons = try [DialogButton(title: "Delete", isEnabled: true), DialogButton(title: "Save", isEnabled: true)]

        let sheet = try #require(await question(reader, window))
        #expect(sheet.title == "Do you want to save?")
        #expect(sheet.message == "Your changes go away.")
        #expect(sheet.choices == .buttons(buttons))

        app.changeFirst([.window("Film.mov"), .window("", isModal: true, Self.save)])
        #expect(try #require(await question(reader, window)).choices == .buttons(buttons))
        app.changeFirst([.window("Film.mov"), .window("Settings", Self.save)])
        #expect(await question(reader, window) == nil)
    }

    @Test("The question in front is the question, also over a sheet or on another window [control:job-top-question]")
    func questionInFrontIsTheQuestion() async throws {
        let progress = FakePart.sheet([.text("Exporting"), .bar(5, of: 10)])
        let full: [FakePart] = [.text("The disk is full."), .button("OK")]
        let app = FakeJobWindows([.window("Film.mov", [progress])])
        let (reader, window) = try await follow(app)

        for sheet in [progress, .sheet(Self.save)] {
            app.changeFirst([.window("Film.mov", [sheet]), .window("", isModal: true, full)])
            #expect(try #require(await question(reader, window)).title == "The disk is full.")
        }
        app.changeFirst([.window("Film.mov", [progress]), .window("", isModal: true, full + [.sheet(Self.save)])])
        #expect(try #require(await question(reader, window)).title == "Do you want to save?")
        app.changeFirst([.window("Film.mov"), .window("", isModal: true, full), .window("", isModal: true, Self.save)])
        #expect(try #require(await question(reader, window)).title == "The disk is full.")
        app.changeFirst([.window("Film.mov"), .window("", isModal: true, full + [progress])])
        #expect(await reader.look(at: window) == .running(title: "Film.mov", .percent(50), isInAnotherWindow: true))
    }

    @Test("A sheet below a new modal question gets no press [control:job-press-below]")
    func sheetBelowAModalQuestionGetsNoPress() async throws {
        let app = FakeJobWindows([.window("Film.mov", [.sheet(Self.save)])])
        let (reader, window) = try await follow(app)
        let dialog = try #require(await question(reader, window))
        app.state.withLock { state in
            state.windows.append(FakeJobWindows.add(
                .window("", isModal: true, [.text("Sure?"), .button("OK")]),
                to: &state
            ))
        }

        #expect(await ready(reader, button: 0, of: dialog, in: window) == nil)
    }

    @Test("A sheet with a progress bar is work and no question")
    func sheetWithProgressIsWork() async throws {
        let app = FakeJobWindows([.window(
            "Film.mov",
            [.sheet([.text("Exporting"), .bar(5, of: 10), .button("Cancel")])]
        )])
        let (reader, window) = try await follow(app)

        #expect(await reader.look(at: window) == .running(title: "Film.mov", .percent(50)))
    }

    @Test(
        "A dialog that needs more than a button offers no button [control:job-open-only]",
        arguments: ClosedDialog.all
    )
    func dialogThatNeedsMore(closed: ClosedDialog) async throws {
        let app = FakeJobWindows([.window("Film.mov", [.sheet(closed.parts)])])
        let (reader, window) = try await follow(app, bundleID: closed.app)

        let dialog = try #require(await question(reader, window))
        #expect(dialog.choices == .openOnly(closed.reason))
        guard case .refused(.dialogChanged) = await reader.prepare(button: 0, of: dialog, in: window) else {
            Issue.record("A dialog with no offered button got a press")
            return
        }
    }

    @Test("A press goes to one button, one time [control:job-press-exact]")
    func pressGoesToOneButton() async throws {
        let app = FakeJobWindows([.window("Film.mov", [.sheet(Self.save)])])
        let (reader, window) = try await follow(app)
        let dialog = try #require(await question(reader, window))

        let press = try #require(await ready(reader, button: 1, of: dialog, in: window))
        #expect(press.refusal() == nil)
        #expect(press.perform() == .done)
        #expect(app.pressed == ["Save"])
    }

    @Test(
        "A dialog that changed or closed gets no press [control:job-press-changed]",
        arguments: DialogChange.allCases
    )
    func changedDialogGetsNoPress(change: DialogChange) async throws {
        let app = FakeJobWindows([.window("Film.mov", [.sheet(Self.save)])])
        let (reader, window) = try await follow(app)
        let dialog = try #require(await question(reader, window))
        let press = try #require(await ready(reader, button: 1, of: dialog, in: window))

        change.apply(to: app, save: Self.save)

        #expect(press.refusal() == change.refusal)
        #expect(await ready(reader, button: 1, of: dialog, in: window) == nil)
        #expect(app.pressed.isEmpty)
    }

    @Test(
        "A question in a new window stops the press on the old question [control:job-press-new-question]",
        arguments: [
            [FakePart.window("Film.mov", [.sheet(save)])],
            [.window("Film.mov"), .window("", isModal: true, save)]
        ]
    )
    func newQuestionStopsThePress(windows: [FakePart]) async throws {
        let app = FakeJobWindows(windows)
        let (reader, window) = try await follow(app)
        let dialog = try #require(await question(reader, window))
        let press = try #require(await ready(reader, button: 0, of: dialog, in: window))

        app.open(.window("", isModal: true, [.text("The disk is full."), .button("OK")]))

        #expect(press.refusal() ?? press.perform() == .dialogChanged)
        #expect(app.pressed.isEmpty)
    }

    @Test("The last look at a question ends after 1.5 seconds or with the right [control:job-press-limits]")
    func lastLookHasLimits() async throws {
        let lines = (0 ..< 40).map { FakePart.text("Line \($0)") }
        let app = FakeJobWindows([.window("Film.mov", [.sheet(Self.save)] + lines)])
        let (reader, window) = try await follow(app)
        let dialog = try #require(await question(reader, window))
        let press = try #require(await ready(reader, button: 0, of: dialog, in: window))
        var looks = 0

        #expect(press.refusal() == nil)
        #expect(press.refusal { looks += 1
            return looks < 20
        } == .notReady)
        app.state.withLock { $0.readDuration = .milliseconds(50) }
        let start = app.now
        #expect(press.refusal() == .failed)
        #expect(app.now - start <= .milliseconds(1600))
    }

    @Test("A closed window, a closed app and a slow app are different [control:job-gone]")
    func windowAndAppThatWentAway() async throws {
        let app = FakeJobWindows([.window("Film.mov")])
        let (reader, window) = try await follow(app)

        app.state.withLock { $0.readDuration = .milliseconds(400) }
        app.changeFirst([.window("Film.mov", [.bar(1)])])
        #expect(await reader.look(at: window) == .notResponding)
        app.state.withLock { $0.readDuration = .zero }
        app.removeWindow()
        #expect(await reader.look(at: window) == .windowClosed)
        app.state.withLock { $0.isRunning = false }
        #expect(await reader.look(at: window) == .appQuit)
        app.state.withLock { $0.isRunning = true
            $0.failure = .notAllowed
        }
        #expect(await reader.look(at: window) == .accessNeeded)
    }

    @Test("With no window, or with no permission, nothing is followed")
    func nothingToFollow() async throws {
        let front = try front("com.example.film")
        let empty = FakeJobWindows([])
        #expect(await AccessibilityReader(port: empty).follow(front) == .refused(.noWindow))
        empty.state.withLock { $0.failure = .notAllowed }
        #expect(await AccessibilityReader(port: empty).follow(front) == .refused(.accessNeeded))
    }

    private func follow(
        _ app: FakeJobWindows,
        bundleID: String = "com.example.film",
        bundle: URL? = nil
    ) async throws -> (AccessibilityReader, FollowedWindow) {
        let reader = AccessibilityReader(port: app)
        guard case let .following(window, _) = try await reader.follow(front(bundleID, bundle: bundle)) else {
            throw AccessibilityFailure.gone
        }
        return (reader, window)
    }

    private func front(_ bundleID: String, bundle: URL? = nil) throws -> FrontApp {
        try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID(bundleID), name: "Film"),
            opensWebPages: false,
            bundle: bundle
        )
    }

    private func question(_ reader: AccessibilityReader, _ window: FollowedWindow) async -> DialogLook? {
        if case let .asks(_, dialog, _) = await reader.look(at: window) { dialog } else { nil }
    }

    private func ready(
        _ reader: AccessibilityReader,
        button: Int,
        of dialog: DialogLook,
        in window: FollowedWindow
    ) async -> PreparedDialogPress? {
        if case let .ready(press) = await reader.prepare(button: button, of: dialog, in: window) { press } else { nil }
    }
}

enum DialogChange: CaseIterable {
    case closed
    case sameTextsInANewDialog
    case text
    case buttonOff

    var refusal: JobAnswerResult {
        .dialogChanged
    }

    func apply(to app: FakeJobWindows, save: [FakePart]) {
        switch self {
        case .closed: app.show([.window("Film.mov")])
        case .sameTextsInANewDialog: app.show([.window("Film.mov", [.sheet(save)])])
        case .text: app.edit("AXStaticText") { $0.text = "Do you want to erase the disk?" }
        case .buttonOff: app.edit("AXButton") { $0.isEnabled = false }
        }
    }
}

struct ClosedDialog: Sendable {
    var app = "com.example.film"
    let parts: [FakePart]
    let reason: DialogOpenReason

    static let all = [
        Self(parts: [.text("Name"), FakePart(role: "AXTextField"), .button("OK")], reason: .needsMore),
        Self(parts: [.text("Password"), FakePart(role: "AXSecureTextField"), .button("OK")], reason: .needsMore),
        Self(parts: [.text("Kind"), FakePart(role: "AXPopUpButton"), .button("OK")], reason: .needsMore),
        Self(parts: [.text("Which?"), .button("Keep"), .button("Keep")], reason: .needsMore),
        Self(parts: [.text("Wait")], reason: .needsMore),
        Self(parts: [.text(String(repeating: "x", count: 257)), .button("OK")], reason: .tooLong),
        Self(app: "com.apple.systempreferences", parts: [.text("Allow?"), .button("Allow")], reason: .protectedApp),
        Self(app: "com.apple.keychainaccess", parts: [.text("Allow?"), .button("Allow")], reason: .protectedApp)
    ]
}
